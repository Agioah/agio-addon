# 03 - Auction House UI, Unified Sell & Middle-Click Flip Radar

## Window Architecture (`Agio_AH`)

- Resizable `AgioAHFrame`, built with `Theme.Window.Create` and painted from the generated tokens through `Agio.Theme.Paint` (see `docs/spec/07-THEME-AND-PRESENTATION.md`). No window calls a layer directly; its sections follow `uiNavigation` through `Theme.Nav`.
- **Size:** the normal mode opens at 1232 x 680 for every player (owner, 2026-12-27: 10% wider than the former 1120 x 680), between 900 x 560 and 1500 x 960. Browse mode (Ver subasta) keeps its own size, 880 x 642, between 800 x 520 and 1500 x 960. A size the player saved under `windowLayout.ah` or `windowLayout.ahView` is kept as it is: no migration. Moving the window saves its size too, so a window the player has moved or resized keeps that size.
- The title bar has a **native icon** just left of the close button (the shared `Theme.CreateNativeButton`, tooltip "Mostrar la casa de subastas de WoW" / "Show the WoW Auction House"). It hides Agio, shows an info toast "Mostrar la casa de subastas de WoW: Agio se oculta" / "Show the WoW Auction House: hiding Agio" (`ah_native_toast`) and shows Blizzard's native `AuctionHouseFrame` (zero taint, zero mutation of `AuctionHouseFrame.Tabs`). It is hidden in browse mode. There is no "WoW UI" text button.
- **Back to Agio (return icon on the game's window).** While Blizzard's `AuctionHouseFrame` is on screen and not parked (after the native icon was clicked), the game's window shows an icon just left of its own close button, tooltip "Volver a Agio" / "Back to Agio". It is Agio's mark (`minimap_mark`, tinted with the accent, no new art). A click parks the game's window as Agio does (`NativePanels.Park`), shows Agio's window again and keeps the house session open: no close and no new query beyond what a normal show does. The show is the one function the opening of the house also uses (`AHFrame`'s `ShowHouseWindow`): Agio's window and the buy lists window come back in the state they had (minimised or open), and the tabs are laid out again. The tooltip is read on every hover, so a change of language applies at once. The icon shows only while the module `Agio_AH` is on, the game's window is on screen and it is not parked. Like the native icon, it has no combat or purchase gating, and the click always works, any number of times.
  - Shared piece: `Agio.NativeReturn` (`addons/Agio/UI/NativeReturn.lua`), the same one `Agio_Mail` (`docs/spec/04-FASTMAIL-SQL-AND-FSM.md`) and the profession window (`docs/spec/08-PROFESSIONS-HUB.md`, section 3b) use. It is an icon-only frame of Agio's own, a child of the game's window and anchored to its close button, so it moves, scales and hides with that window. It never writes a field on a Blizzard frame, never hooks or replaces its scripts, and it is not protected. The close button is the window's `CloseButton` field, else the global `<FrameName>CloseButton`. If another addon removed or replaced it, the icon is not drawn and one warning is logged (module `native`, event `return.degraded`); a close button that another addon only moved keeps the icon beside it. A window's own maximise/minimise button (`MaximizeMinimize`, when this client has it) is read only: while it is shown the icon sits left of it, and it follows that button when it shows or hides.
- Four window tabs: `Comprar` (Buy), `Vender` (Sell), `Sniper`, `Mis Subastas` (My Auctions). Opens on `AUCTION_HOUSE_SHOW`; no slash command opens it.
- **Window layout** (see `docs/spec/01-CORE-API.md`, "Window tabs"):
  - Footer band (38 px, 1 px inside the bottom edge, as the prototype's `.ft`): the four tabs at its left (98 x 24 px each, 4 px apart), then fixed slots
    for the Full Scan button (136 px), the loading bar and its text (cut with an ellipsis to fit its slot) and the gold
    (96 px, right aligned, 10 px from the right edge): the coin icon and the amount as the prototype's footer, `Agio.Money.FormatCompact`
    (`1.243g` from 1,000 gold, `12g 40s` below). A changing status text or gold value never moves the other slots.
  - The content (views, side chart and column splitters) fills the space between the title bar and the footer band, 8 px from each side.
  - **Pane dividers:** the splitters between the panes of the window (the left column, the offer grid and the side chart) are
    draggable. Their positions are kept (`ahCol1Ratio`, `ahCol3Ratio`, `buyNavSplitRatio`) and reset from the **Window layout**
    row (button `Reset`, es "Restablecer") of the Auction House page of the configuration window. The Buy split (`buyNavSplitRatio`, the divider of the Buy left column between the category tree and the item list, stored as `splitRatio` of `windowLayout.ah_buy`, 0.20 to 0.75) goes back to 40 % with that reset.
  - **Offer columns** are chosen in the Columns section of the Auction House page of the configuration window (chips to show or
    hide, drag to reorder, reset); see `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, "Column chooser".
  - The Full Scan does not cover the window: its status shows in the loading bar of the footer.
  - **Guided tour:** the Auction House has tours for `Comprar` (`buy` and `buy_browse`), `Vender` (`sell`), `Sniper` (`sniper`) and `Mis Subastas` (`auctions`). Each section's tour starts by itself once after the welcome is finished and can be run again from the title bar `?` button; see "Guided tour" in `01-CORE-API.md`. The `buy` and `buy_browse` tours are the one guide of the window and the docked buy lists window: near their end they append the lists window's shared steps (picker, add, refresh, order, row, group with its scroll reveal; the refresh step is skipped in browse mode because its button only refuses the action), and close on the minimise button or the strip when the lists window is minimised. The lists window has no tour, "?" or automatic start of its own. With the lists minimised only the strip step is shown. The guide never opens, minimises or changes the lists window except the group's scroll reveal.
- **AH-Scoped `R` Refresh:** active only while `AgioAHFrame:IsShown()`, strictly blocked when `InCombatLockdown()` or `GetCurrentKeyBoardFocus() ~= nil` or modifier keys are held, rate-limited (~0.4s).
- **Quick search from other windows (`Agio_AH/Core/QuickSearch.lua`):** with the Auction House open at the auctioneer (never in browse mode), Shift + right click on an item of another window (bags, a tooltip's item, another addon's frame) searches that item in the Buy tab, as `AHFrame.ShowBuyItem`. The click does nothing on a bound bag item, on an item that cannot be auctioned, or on the Auction House window itself. The modifier is the preference `ahQuickSearchModifier`: `shift_right` (the default), `ctrl_right`, `alt_right` or `off`. The configuration window has no control for it, so the player keeps the default. The first step of the Buy tour tells the player about it.

## Auction House timing: openings and selections (`OpenTiming`, #71)

The timing lives in `Agio/Core/OpenTiming.lua`; it measures Agio's own work and the frames after it. It never changes what the
player sees.

- **Debug mode only.** The measures run only while debug mode is on: the `debugLogEnabled` preference (Agio.LogDebugOn, Core/Log.lua),
  in every build (player and development), off by default, set in the configuration window's Data page (LOG section). With it off
  nothing is measured: no frame is watched, no memory is read, no clock is read, no timing line is written and no timing is kept for
  the error report. Turning it off in the middle of a measure stops the watch at its next frame; turning it on again measures the
  next opening or click. The Buy tab's search timing (`SearchTiming`, the `search.timing` line of a drawn search) follows the same rule;
  its `search.timing.lost` line is an error log and is always written.

- **Openings.** Two routes open the window: the auctioneer (`AUCTION_HOUSE_SHOW`) and **Ver subasta** (browse). Each opening is
  one measure, with steps timed in order. Auctioneer: `house`, `others` (listeners before the window), `build`, `native`,
  `switch` (only when an open browse switches to the normal mode), `window` (with `window.layout` and `window.tab` inside it),
  `lists`, `history`, `ranking`. Browse: `build`, `prepare`, `mode.layout`, `mode.side`, `mode.rest`, `window`, `tab` (when the
  window was shown), `lists`, `index`, `history`. The measure also reads the client's memory (`collectgarbage("count")`) before
  and after the opening.
- **Watch.** For 3 s after the opening the frames are counted: frames over 50 ms, and the slowest frame with its moment and the
  memory it gave back (a collection pause). The watch allocates nothing per frame.
- **Log line (one per opening).** With debug mode on: `warn` when Agio's steps total more than 50 ms or a frame goes over 100 ms, else
  `info`. With debug mode off no line is written at all (the saving rules of the log are in `01-CORE-API.md`). The line names the route, the steps, the
  slowest frame and the step that gave back the most memory (`collectedIn`). No names, no item, no player data.
- **Selections.** A click on an item row (Buy tab, Ver subasta, and the Buy lists window, which loads the item in the Buy tab)
  is one measure with the steps `offers`, `history`, `search`, `list`, `rows`, `chart`, `event`, in order. Its **click ms** is
  Agio's synchronous work. A click that raises an error is not measured, and the next click (in a later frame) starts a new
  measure; a click inside a click (the same frame) is part of the outer one.
- **Answer.** The server's answer comes after the click, as the Auction House result events: the offers of a search
  (`COMMODITY_SEARCH_RESULTS_UPDATED`, `ITEM_SEARCH_RESULTS_UPDATED` and their `_ADDED` pages) and the browse results
  (`AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` and `_ADDED`). Agio times **answer ms**: the time its listeners take for those
  events while the watch of the click is open. It covers everything the events trigger inside Agio in the same frame (the
  offers, the history record, the latest prices, the browse index, the lists and the chart). Zero when no answer came in the
  watch. The time the server takes to answer is not measured.
- **Watch of the selection.** For 2 s after the click the frames are counted, as for an opening: the slowest frame, its moment
  and the memory it gave back. A new click closes the watch of the one before (it is logged then). The watch allocates
  nothing per frame.
- **Slowest selection.** The slowest selection of the session is ranked by the worst of its click ms, its answer ms and its
  slowest frame. A normal click allocates nothing (the steps are numbers in a fixed array).
- **Selection log line.** `warn` when the click or the answer takes more than 50 ms, or a frame goes over 100 ms, and at most
  once every 10 s; a normal selection writes nothing. The line names the route, the click ms, the answer ms, the slowest frame
  and its moment, the memory freed in the worst step (`dropKB`) and the click's steps. Without the client's frames (tests) the
  click is logged at once.
- **Error report.** The About page report (section "About page" in `05-DASHBOARD-CONFIG-TOOLTIPS.md`) shows the last opening
  (`cfg_rep_opening`) and the slowest selection of the session (`cfg_rep_selection`): the ranked ms, the click ms, the answer
  ms, the slowest frame and its moment, the route, the memory freed in the worst step and the steps, in es and en.
- **Not measured.** Drawing, fonts and the client window (they are inside the frames, not split out), the time the server takes
  to answer, the answers that arrive after the watch of their click, and the time the client spends outside Agio's functions.
  The numbers are the cost inside Agio's steps and the frames around them.

## Strict rule: buyout only, never a bid

**Agio never places an Auction House bid.** Every non-commodity purchase is a full-stack buyout,
and the client must never receive a bid that merely happens to be accepted ("Puja aceptada").

- **Live verification before the purchase call.** For a non-commodity row, `Agio.AH.Buy` (`Adapters/AH/AuctionBuyService.lua`) re-reads the
  live auction row at click time (`GetAuctionItemInfo("list", index)` on the legacy path, or the
  `C_AuctionHouse` search-result info that produced the offer) and requires **all** of:
  1. the row still exists at the same index and is the same item (item id, plus count/link when the
     client exposes them);
  2. `buyoutAmount` / `buyoutPrice` is `> 0` (the row has a buyout, `hasBuyout`);
  3. the live `quantity` matches the quantity of the offer that was displayed.
     The decision is the pure rule `BuyValidation.ValidateBuyout(expected, live)`, registered in the buy service with
     `Agio.AH.Buy.SetBuyoutValidator`; the service builds `expected`
     from the clicked offer (stable `OfferKey`, item, quantity, whole-stack buyout) and never calls
     `PlaceBid` unless the rule returns `true` with the live amount.
- **Buyout-only offers.** `GetSearchOffers` never uses `minBid` as a price: a row without a buyout is
  not a purchasable offer at all, so the grid can never turn a bid into a buyout. The row button of an
  offer marked `hasBuyout = false` is dimmed and inert.
- **Exact amount.** The third argument is exactly that live whole-stack buyout
  (`GetAuctionItemInfo` `buyoutPrice` / `C_AuctionHouse` `buyoutAmount`). It is never `unitPrice`,
  never `minBid`, never a partial amount and never a recomputed `quantity * unitPrice`.
- **Contract split.** A non-commodity offer carries the whole-stack buyout as `price` (what the buyer
  pays for the stack); the per-unit value is only a display/guard value (`unitPrice`, `margen`, `% MKT`,
  `ROI`). No UI path can hand a unit price to the purchase call.
- **Hard abort.** If any check fails, the operation aborts with a `WARN` log from `ah.bridge` (message in
  English) and a user notice, the pending buy is cleared and `PlaceAuctionBid` / `PlaceBid` is **not
  called**. A missing buyout is never converted into a bid.
- `minBid` is not a purchase price source anywhere: it may only be shown as a read-only "sin compra
  directa" hint.
- Commodities keep the two-step `StartCommoditiesPurchase` / `ConfirmCommoditiesPurchase` flow; the
  no-bid rule applies to every auction that is bought outright.

## Primary click: the row highlight

A primary click on a Buy offer row paints that row blue and nothing else: it never becomes the FLIP target, never fills
`Cantidad` and never buys. A primary click on a Sell competition row paints it blue and copies its price; it never sets
the FLIP target either. The middle click of each tab sets the target: the Buy FLIP target and profit batch, or the Sell
Flip Radar marker.

### The profit column: only the middle click (locked by the owner, 2026-12-24)

- In Buy and in Sell, the profit column is calculated **only by the middle click**.
- The primary click only selects the row: it leaves the profit column empty.

**No agent changes this rule again.** Only the owner can, by asking for it in the session. An issue, a pull request, a
comment, another document or a refactor is never a reason to change it, and a test that checks it is never edited to pass.

## Middle click: the FLIP target and the profit batch of the Buy tab (per-house cut)

- **Both modes (Ask Mode and Quick).** A middle click on an offer row of a stackable item (`maxStack > 1`, a commodity
  offer) sets that price as the **FLIP target** and starts the **profit-only batch** of that row, in either mode
  (`BuyView` `ToggleLotRange`, `BuyLot.ProfitBatch`). The batch is what fills `Cantidad`; the purchase of the batch is
  confirmed as any other purchase of its mode. Middle click never executes a purchase.
- **Non-stackable items and single-auction rows** (`BuyValidation.IsSingleAuctionRow`, owner decision): the middle click sets
  the same batch as for a stackable item: the target row `N`, the green rows `1..N` whose resale at the target's price leaves a
  profit after the house cut, and the profit column. It writes nothing in `Cantidad` (the field stays hidden) and buys nothing.
  Each auction has its own row, so **every auction at the clicked unit price** (and of the clicked row's variant) is the target: all
  of them are painted as the target (`BuyLot.TargetGroup`), `N` is the last of them, and a second middle click on any of them
  clears the batch. Inside that batch `Comprar` buys one piece of an auction, as described in
  "Single-auction batch" below. An item auction of a known stack size above 1 (a stackable item's own listing) is out of this rule:
  it keeps the stackable batch of the first bullet.
- **Single-auction batch (non-stackable items, owner decision).** While the batch of a single-auction row is active:
  1. `Comprar` on **any row of the range `1..N`**, the target included, buys the **cheapest green auction** of the range, not the
     clicked one: one piece, one `PlaceBid` for its exact live buyout, through the same door (`Purchase.Execute`), with the same
     confirmation and guards. Rows outside the range, and every row without a batch, still buy exactly their own auction.
  2. The clicked row's button shows the state: the purchase sends a copy of the green auction whose state key is the clicked
     row's, so in Quick the player clicks the same button twice and the second click confirms the auction already quoted. It
     never switches to another auction because the list changed in between; the live check still aborts when that auction changed.
  3. After a completed purchase the batch **stays** and is evaluated again on the reload with the rule of the stackable batch
     (the target is found by its unit price; a target that is gone clears the batch). The next click buys the next cheapest green
     auction.
     A purchase that takes a whole auction (a row of one piece) removes its row from the list on screen and asks **no search**:
     the prices of the other rows did not change. The list is read again, once, only when it cannot be right without it: the
     purchase failed because the auction changed (price changed, gone, refused by the game or not confirmed), no green auction is
     left, or the row holds several pieces (equal auctions under one id: only the server knows the id of the next one). New
     auctions of other players appear on that reload or with R. Purchases outside a batch reload the list as always.
  4. Between a completed purchase and the answer of its reload the list is old. The pieces bought since that answer are counted
     per auction and a row with no piece left is skipped; the copy carries the pieces still to buy, so the live check compares
     like with like. The count is reset when an answer arrives.
  5. The player's own auctions (`isMine`) and the rows without a buyout are never picked and never green.
  6. When no green auction is left, `Comprar` inside the range buys **nothing** and shows one short toast (es/en,
     `toast_batch_no_green`). It never falls back to the target: a player who clicks again would buy it at the resale price.
  7. Variant: the search rows carry their own item key (item level and suffix, `ItemSearchResultInfo.itemKey`), so one search can
     list several variants of an item. Only rows of the same variant as the target are green or bought; a row whose variant is not
     read is treated as the target's.
- **Target and net.** The clicked row `N` (unit price `P`) is the resale target. Its net return is the cut of the house
  that is open now: `P_net = P - floor(P * pct / 100)`, with `pct` 15 at the neutral house and 5 at the player's own
  house or while the Auction House is closed. It is read live from the core (`Agio.CalcAHNet`, through
  `BuyLot.NetAfterCut`). `Agio_AH` never re-implements the formula.
  - Rows are evaluated from row `1` (cheapest) through row `N`. A row is **profitable only when
    `unitPrice < P_net`**.
  - **Only profitable rows are painted emerald green (`0.047, 0.824, 0.616`) and only their quantity is
    accumulated into `Cantidad`.** Rows inside `1..N` whose `unitPrice >= P_net` are never painted green
    and never added; they neither stop nor extend the batch (the target keeps its accent paint).
  - The clicked row `N` is the **target**: it is painted with the accent colour and the `FLIP` column
    shows `Objetivo` on it. The rows below the target that are profitable show the net unit profit
    `P_net - unitPrice`; every other row shows `—`.
  - While the batch is active, the row `Comprar` buys **only the profitable units of the batch**, in both modes, even
    when the clicked row is the target itself: the target row is never bought above the margin cut.
  - The advisor above the grid is **informational only** (no buttons): it shows the profitable units,
    the number of stacks/lots, the total spend and the estimated net profit. When no row in `1..N`
    satisfies `unitPrice < P_net`, it states that there is no margin after the cut, `Cantidad` stays
    empty and no row is painted green.
  - **Wallet-share warning:** when the batch `gasto` (its exact `cost`) is more than **25 % of the
    player's current money** (`GetMoney`, gold + silver + copper), the advisor shows a red warning
    above the grid: `⚠ El gasto supera el 25 % de tu dinero` (en: `⚠ Spend is over 25 % of your money`; localized es/en, the number is derived from `BuyLot.WALLET_SPEND_WARN_RATIO`), and **the whole advisor bar turns red**
    (background and top edge, `OfferGrid.AdvisorBarColors(true)`; emerald again for a normal batch). It
    uses the same batch cost shown in the bar, appears in the Buy and Sell advisors, clears with the
    batch/radar and never blocks or changes the advisor's purchase. The ratio is one named constant
    (`BuyLot.WALLET_SPEND_WARN_RATIO = 0.25`); the comparison is the pure `BuyLot.ExceedsWalletShare`, the text is
    `BuyLot.WalletWarningText`, and the money read is `Agio.Money.PlayerCopper`. The purchase guard of `BuyPolicy` applies
    the same 25 % rule to a purchase's total (see "Safe-buy guard").
  - A second middle click on the same row clears the batch and its target paint; typing in `Cantidad`
    clears the green batch but never changes the preference.
  - In **stacks** mode (see "Top bar") the field receives the batch's whole stacks (`BuyLot.StacksOf`); a part of a
    stack is not counted. The batch is not filled while the stack size is unknown. In **Max** the field is hidden: the
    batch is written in units, and `Comprar` on the batch buys those units.
- **Nothing else computes the batch.** Pressing `Comprar` never expands the purchase to the maximum or to the
  profitable range on its own. Without a batch, the row `Comprar` follows the quantity rule (see "Row `Comprar` /
  `Confirmar`"): in units and stacks the typed `Cantidad` is respected and an empty or `0` field buys nothing (Max does not read the field).
- The same per-house cut feeds the safe-buy guard (`FlipRadar.NetTarget`, which calls `Agio.Money.NetAfterCut`) and the
  Sell tab radar, so the ceiling shown in the bar, the guard and the `FLIP` column can never disagree.

## Safe-buy guard (always on)

Every purchase, in every mode, validates the unit price before executing:

1. **Flip ceiling:** if a Flip reference is available and `u >= P_net`, an explicit confirmation is required.
2. **Market ceiling:** otherwise, if `marketPrice > 0` and `(u / marketPrice) * 100 > Config.safeBuyMaxPctMarket`
   (default `120%`), an explicit confirmation is required.

The guard is independent of the purchase mode. `BuyPolicy` gives the same warnings in both modes: a purchase whose unit price
exceeds the safe ceiling, or whose total is above 25 % of the player's money (`wallet_share_25`), needs the player's
confirmation. Ask Mode asks it in the modal; Quick asks it with the row's `Confirmar` click.

**The warning is in the quote bar.** While the price is over the limit, the bar above the offers (the one with
`N uds | cotización X`) turns red and ends with `⚠ 130% del mercado (tope 120%)` (en: `130% of the market (limit 120%)`), or
`⚠ Límite rentable: X/u` for the Flip ceiling (`Coordinator.PriceWarning`). The price goes before the 25 % warning. It shows as
soon as a row is selected, before `Comprar`. The modal stays short: its title names the warning (`Precio al 130% del mercado`,
`Precio sobre el límite rentable`, `Gastas el 62% de tu oro`) and its message is the question alone. Quick opens no toast in the
Buy tab; a Sniper lot and an offer of the Sell tab show one toast with that title.

A Sniper lot in Quick follows its kind: a single-auction lot waits for that confirmation only over the safe-buy ceiling, and a commodity lot (a batch) always asks its quote on the first click and waits for the second click on `Confirmar`, which confirms the price (see "Mode hierarchy").

A commodity budget is compared **like for like**: the cost ceiling is the exact total of the plan on screen and the unit
ceiling is its most expensive unit (the clicked row's price, or the middle-click lot's target). The ceiling is **hard**: a
quote above it, or a quote that covers a different quantity, is a price change that aborts the buy (pending state cleared,
Ask modal closed), never a purchase. When the market no longer covers the typed quantity at or below the ceiling, the plan
buys what is on sale there (partial fill) instead of raising the price.

Every commodity quote logs `info buy.quote` with `itemID`, `qty`, `expectedTotal` (the list total), `quotedTotal`, `quotedUnitPrice` and `accepted`.

## Stackable vs non-stackable items (`maxStack`)

- `Agio/Core/ItemInfo.lua` is the single owner of the classification for every module. It reads the client metadata (`C_Item.GetItemInfo` / `GetItemInfo`, 8th return value `maxStack`), caches it per item id and asks once with `RequestLoadItemDataByID` while the item is still uncached. An uncached item is treated as stackable, which preserves the legacy buy behaviour until the client answers.
- `maxStack > 1` is stackable (materials, ore, herbs, cloth, consumables); `maxStack == 1` is non-stackable (weapons, armor, trinkets, recipes, pets, mounts, bags). `Agio.AH.Query` copies `maxStack` (and the item `link`) onto browse items, search offers, bag items and owned auctions; `Contracts.MakeItem`/`MakeOffer` preserve both fields.
- `BuyValidation.IsNonStackable` and `BuyValidation.PlanCheapestPurchase` are the pure rules the views consume; tests cover them without a client.
- **Single-auction rows (`BuyValidation.IsSingleAuctionRow`).** A row is bought one auction per click when its item is
  non-stackable (`maxStack == 1`), or when its stack size is still unknown and its offer is an item auction
  (`isCommodity == false`). Such a row has no quantity and is bought one piece per click: an item auction is sent as its
  own auction, whatever quantity the request carries, and a commodity offer of a non-stackable item is planned for one unit.
  The guard `BuyValidation.SingleAuctionRefusal` runs in `Purchase.Execute` before any client call: a commodity request of
  more than one unit on a single-auction row is refused with an `error` log (`purchase.single_auction_refused`) and the toast
  `single_auction_refused` (es/en), and nothing is sent.

## Buy tab: quantity bar, row Comprar and the mode hierarchy

### Top bar

- **Search:** Enter or a click on the magnifier of the Buy search box runs the search (`Theme.OnSearchSubmit` in `BuyView`): the box
  loses the focus and the live search runs. Every search box of the addon submits this way (`Widgets.OnSearchSubmit`).
- **No `Comprar` / `Confirmar` button exists in the top bar.** The only `Comprar` / `Confirmar`
  buttons are the plain-text buttons of each offer row.
- **Item subtitle under the name (#241).** For equipment (weapons and armor), the line directly under the item's name in
  the Buy header shows `Nivel de objeto %d` / `Item level %d`. For containers (bags, quivers, profession bags), it shows
  `%d ranuras · %s` / `%d slots · %s` (or `%d ranuras` / `%d slots` without a subtype) only when the real capacity can be
  read; if it cannot be read, nothing is shown rather than a guess. Other items show nothing. The header reserves the
  subtitle space so late-arriving data completes the line without moving the header.
- **Stackable item (`maxStack > 1`):** the top bar shows the unit pills and the `Cantidad` box (see "Unit selector"),
  with no separate label. The empty box shows the placeholder `Cant.` / `Qty` (never `Auto`), and its tooltip says that
  an empty or `0` field buys nothing and that the quantity is taken from the cheapest offers (`qty_placeholder`,
  `qty_tip_buy`, `qty_tip_zero`, es/en). In Max the box is hidden.
- **Non-stackable item (`maxStack == 1`) and item auctions (`isCommodity == false`):** the unit pills and the `Cantidad`
  box are completely hidden, in every saved unit (`BuyValidation.ShowQuantity` is false). A non-stackable item never shows
  them, whether the saved catalog or the client knows its stack size. While the stack size is still unknown they stay hidden
  too, until the item or one of its offers proves a commodity (`isCommodity == true`); they appear once the stack size or
  a commodity offer is known, in every saved unit.
- **Unit selector `Cantidad | Max | Stack`.** Left of the `Cantidad` field, a segmented control with three pills
  (`qty_unit_units` "Cantidad", `qty_unit_max` "Max", `qty_unit_stacks` "Stack") sets the unit of the purchase. Left to
  right the header reads: title, pills, the `Cantidad` field, `× N` (Stack only), favourite star. The pills exist only for
  a stackable commodity. The control is the only control of the Auction House window that writes the preference
  `ahQtyUnit` (`"units"` by default, `"max"` or `"stacks"`; any other saved value reads as `"units"`), through
  `Agio.Config.Set`: the one exception to the configuration rule, documented in `AGENTS.md`. The configuration window does
  not show this preference.
  - **Cantidad (`units`):** the field counts units, as described in the rules below. The clicked row's unit price is the
    ceiling: only units at that price or below are bought, and the quantity is reduced (partial fill) when needed.
  - **Max (`max`):** the field is hidden and no number is needed. `Comprar` buys every unit from the cheapest offer up to
    and including the clicked row (`BuyValidation.MaxUnits`: the same walk as the middle-click lot, without the profit
    filter). It goes through the same plan (`PlanCheapestPurchase`) and the same single buy flow as units: the Ask Mode
    confirmation shows the real unit count, the price ceiling and the price-change check apply, and a partial fill is
    handled alike. An empty field is never read, so it is no refusal in Max.
  - **Stack (`stacks`):** the field counts whole stacks of the item's stack size, and `× N` (the stack size) is shown
    beside the field while the size is known. The tooltip is `qty_tip_buy_stacks`. A commodity purchase of `n` stacks
    buys up to `n × maxStack` units from the cheapest offers at or below the clicked row's unit price
    (`PlanCheapestPurchase`); the last stack may be partial, the quantity is reduced when the ceiling does not cover it,
    and the plan counts the stacks it makes (`ceil(units / size)`).
  - **Unknown stack size:** `BuyValidation.StackSize` reads `ItemInfo.MaxStack` (the saved catalog, then the client). While
    it is unknown nothing is bought: a toast `toast_stack_unknown` (warn) asks to try again, and the middle click fills nothing.
  - **Texts.** The confirmation names the stacks and the units they make (`ask_question_stacks`, `ask_question_stack`); a
    partial fill says so with the stacks (`toast_partial_stacks`, info). In units they say units (`toast_partial`).
  - The selector does not change which price a purchase pays or the safe-buy guards.

### Row `Comprar` / `Confirmar`

- **Last column of the offer grid.** The row button is the last column of the horizontal offer grid. It sits after the
  data columns, scrolls with them and is clipped by the same view; its header slot is an empty text that scrolls with the
  other header labels. While every column fits, the button sits at the right end of the row, 6 px from the edge, and the
  proportional columns end one gap before it. When the columns do not fit, the button scrolls out with them and is shown
  whole when the scroll reaches its end. The grid reserves no band on the right: the offer columns use the full width.
  The label, the behaviour and the plain-text rule are unchanged.
- **Readable, never clipped.** The row action button is as wide as its widest label at the current text scale
  (`Agio.UI.OfferGrid.BuyWidth`: `Comprar` and `Confirmar`), and never narrower than its minimum: `92 px` in the Buy grid,
  `54 px` compact and `60 px` otherwise in the Sell grid, `64 px` in the Sniper grid. It keeps that width while its label
  switches, so the layout never moves (`Agio.Kit.FitButtonToLabels`, `Agio.Kit.LabelsWidth`). Its label is a `WordWrap(false)`
  FontString centred with a clean inner padding of at least `6 px` per side, and it shows the full words `Comprar` and
  `Confirmar` at the maximum global text scale (`uiFontOffset = 4`). A label clipped to `"."` or to a single glyph is a
  defect: the width is measured from `GetStringWidth()` of the longest label plus padding and re-measured on every font change.
- **Plain label at rest, always.** The row button shows exactly `Comprar` or exactly `Confirmar`; the
  waiting-dots animation is **not** used on the Auction House row buttons, so no state can rest on `"."`,
  `".."` or `"..."`. While the server answers, the button is disabled/active-styled but keeps its plain
  label.
- **Waiting bar (replaces the waiting messages).** While a request is waiting (the server answers a quote, a purchase or
  a posting), the button shows a **thin indeterminate loading bar**
  along its bottom edge, drawn with a texture (never text, dots or numbers), and keeps its plain label. It applies to
  the row buttons of the Buy tab (`Comprar` / `Confirmar`) and to the `Publicar` button of the Sell tab. The bar uses
  the skin's accent colour, is indeterminate (Blizzard publishes no fixed wait: the bar ends on the client's own signals, not on a
  timer: `COMMODITY_PRICE_UPDATED` / `COMMODITY_PRICE_UNAVAILABLE` for a quote, `COMMODITY_PURCHASE_SUCCEEDED` / `COMMODITY_PURCHASE_FAILED` for a
  purchase, `AUCTION_HOUSE_THROTTLED_SYSTEM_READY` / the existing 5 s
  safety timeout as the only upper bound), moves smoothly (one shared `OnUpdate` for every visible bar, no per-frame allocations), stops
  the moment the wait ends, and is hidden when the window or the button is hidden. Purchase starts and confirms
  (`bid` and `commodity`) are queued by WoW's client throttle (`AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED`), so the waiting
  bar runs normally; if the client queue drops the request (`AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED`), the purchase ends
  with refusal `dropped` and one toast. Real failures (the server refused, the offer is gone, the price
  changed, the request timed out) keep their toast.
- **No permanent lock.** The pending state (the coordinator's single `pending` record in `BuyCoordinator`, plus the
  commodity and item purchases pending inside `Agio.AH.Buy`) is keyed by the item key **and** the live offer it belongs to,
  and it is cleared on: the purchase completing or failing, the busy timeout of a request that never
  received its quote, any abort of the buy service, a list refresh that no longer contains that offer, and
  switching item. A pending button can never survive into a state where clicking it does nothing.
- **Stackable item (`maxStack > 1`), Cantidad and Stack:** `Comprar` walks the offers from the cheapest one down
  (`BuyValidation.PlanCheapestPurchase`). In units, `Cantidad` is the number of units: it buys that quantity from the
  cheapest offers **at or below the clicked row's unit price**, and buys fewer (partial fill) when that price does not
  cover it. In stacks it is whole stacks, with the same ceiling. **An empty `Cantidad` or `0` buys nothing**, in both
  modes (a refusal: an Ask Mode modal for `qty_zero`, a toast in Quick).
- **Stackable item (`maxStack > 1`), Max:** `Comprar` buys every unit from the cheapest offer up to and including the
  clicked row (see "Unit selector"). The field is not read, so an empty field is no refusal.
- **No mode pays above the clicked row:** the price ceiling is the clicked row's unit price (or the middle-click lot's
  target). Units and stacks reduce the quantity when the ceiling does not cover it; they never buy a more expensive row.
  Max walks rows 1..N by its own rule. The safe-buy ceiling is validated against the highest unit price actually used by
  the plan.
- **Non-stackable item (`maxStack == 1`):** `Comprar` buys exactly the item of that row (`1` unit). It has no pills
  and no field in any saved unit; it is never replaced by the cheapest offer and never expanded (`PlanSinglePiece`). The one
  exception is a click inside an active single-auction batch (see "Middle click"), which buys the cheapest green auction of the range.
  The same holds for a single-auction row of an item whose stack size is unknown (see "Stackable vs non-stackable").
- **The route follows the offer, not only `maxStack`.** A row whose offer is an item auction
  (`isCommodity == false`) is bought **directly** (`BuyItem` → `PlaceBid` with that lot's whole-stack
  buyout), even while the item's `maxStack` is still uncached: an item auction is never sent through the
  commodity purchase. The pills and `Cantidad` are hidden for such an item, the middle click sets the single-auction batch
  (see "Middle click"; it never writes `Cantidad`), and a cheapest-first plan that would reach an item auction falls back to
  buying the clicked row outright, except inside an active single-auction batch.
- **Unit price of a non-stackable item.** For an item auction of a non-stackable item (`maxStack == 1`) the grid
  shows the lot buyout itself as the unit price: it is never divided by the quantity the client reports. The
  reported quantity stays as is (the live buyout validation compares it). Stackable item auctions keep
  `buyout / quantity`.
- **Far-below offer notice and Sell opening price (#221).** The rule is shared once by `SellPlanner.FarBelowMedian`,
  `SellPlanner.IsFarBelow` and `SellPlanner.SteppedPrice`:
  - Take the first 5 offers of the item's own variant, sorted by unit price. With fewer than 3 there is no notice and no step.
  - An offer is far below when its unit price is strictly under 50 % of the median unit price of those first 5 offers.
  - In Buy offers and in Sell competition, a warning triangle appears immediately before the unit price inside the price
    column (it takes no column and never moves the price column), with a tooltip explaining why. With Flip on, nothing else
    changes: the marked offer stays green when profitable, counts in the batch, and keeps the triangle if chosen as target.
  - Sell opens its price box on the lowest offer of that variant that is not far below, at its exact price (no undercut, no
    rounding, always a real price of the list). With no offer far below it opens on the lowest price as before. A price typed
    by the player is never replaced, and clicking any row still copies its exact price. In Sell, the triangle tooltip names
    the price the box was set to.
  - Flip, the batch, purchase guards, `ListPrices`, history, scans, the left list and `Mínimo actual` keep using the real
    lowest price. The NPC comparison and `% del mercado` of Sell follow the price in the box.
- **No silent purchase failures.** `BuyCoordinator` logs `buy.route` for every attempt (item, `isCommodity`,
  `auctionID`, quantity, price, `maxStack`). A non-commodity row without `auctionID` logs
  `ah/buy.no_auction_id` plus `ah.buy/buy.item.no_auction_id` and shows a toast instead of doing
  nothing, and a client without `PlaceBid` logs `ah.buy/buy.item.unavailable`.
- **An active batch (middle click), in both modes:** pressing `Comprar` (on any row) buys **only the profitable
  units of the batch**, ignoring a typed quantity and never buying the target row itself (a non-stackable item: one piece per
  purchase and only from the rows of its range, see "Single-auction batch"). Without a batch the
  quantity rule above applies. How the purchase is confirmed depends on the mode (see "Mode hierarchy").
- **Left click (`LeftButton`) on a row:** only paints a simple visual highlight on that row. It never
  changes `Cantidad`, never builds a cumulative range and never buys.
- **`Comprar` selects its row.** The row button highlights its row as a left click does, before the purchase, and the
  highlight is rendered after the purchase call. The purchase requests are the same with or without a previous left click.
- **Pre-quote = what the click buys.** The summary line of the selected row (`uds` and the cost) shows the quantity and
  the cost of the purchase that `Comprar` makes (`BuyValidation.ClickQuote`). In stacks mode with item listings, one
  click buys one listing (the cheapest of the plan), so the quote is that listing, not the total of the plan.
- Every executed purchase is still checked by the safe-buy guard described above.

### Quantity persistence (`Cantidad`)

- `Cantidad` belongs to the **item key** currently selected, not to a transient index. A list refresh of
  the same item (the client's list-update event, `AUCTION_ITEM_LIST_UPDATE` on legacy clients and
  `COMMODITY_SEARCH_RESULTS_UPDATED` / `ITEM_SEARCH_RESULTS_UPDATED` on 16001) re-reads the offers,
  re-renders the rows and re-evaluates the middle-click batch **without clearing the field or the pending
  confirm state**.
- The active middle-click batch survives the refresh by storing the item key and the target unit price, and
  it is re-evaluated against the fresh offers: rows that are still profitable stay painted and summed,
  rows that are no longer profitable are dropped, and the target price is refreshed from the live row.
- If the target offer disappeared, the batch is cleared and the value the batch itself wrote is removed
  from `Cantidad` (a value typed by hand is kept).
- A single-auction batch (non-stackable items, see "Middle click") is not reset by a completed purchase either: it is evaluated
  again on the reload. A failed purchase and a refused one leave it as it is.
- `Cantidad` resets on a real item change (a different item key) and when the Auction House closes
  (`AUCTION_HOUSE_CLOSED` clears the per-item map and the batch). A completed purchase does not reset it (owner decision):
  the number stays, in units and in stacks, whether it was typed or written by a middle-click batch, and the batch
  itself ends with the purchase. The number is never above the units on sale (the clamp of the field). A failed,
  rejected or timed-out purchase never wipes it.

### Mode hierarchy (`ahGoblinMode` vs `ahAskMode`)

There are exactly **two purchase modes and one is always active**: Ask Mode or Quick (the "Modo Goblin" of the
configuration, `ahGoblinMode`; `ahAskMode` is always the opposite of `ahGoblinMode`; see `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`).
There is no third "normal" or one-click mode.

Both modes run the same purchase: one flow in `BuyCoordinator`, one decision in `BuyPolicy` (the same question, the same
warnings and the same texts). They differ only in how the player confirms it. The middle click (the profit batch), the
quantity rule, the unit selector and the price checks are the same in both.

1. **Quick (`ahGoblinMode == true`, default `false`):** `ahAskMode` is off by definition.
   - Uses direct in-button confirmation: on `Comprar` the row button changes to plain `Confirmar`, with **no modal
     window** and no top-bar button; the second physical click performs the purchase.
   - A **non-commodity** row waits for its `Confirmar` click too: the first click turns the row button into
     `Confirmar` and sends nothing; the second click sends the `PlaceBid`. A blocking warning (the
     safe-buy ceiling, or a total above 25 % of the player's money) is in the red quote bar (see "Safe-buy guard").
   - A **commodity** row asks its quote on the first click and waits for the second one (`PENDING_CONFIRM`), whatever
     the warnings.
   - A single-auction Sniper lot is bought directly, unless the safe-buy ceiling applies (then it waits for the `Confirmar` click like any Quick purchase). A commodity Sniper lot is not bought directly: its quote is asked on the first click and its second click on `Confirmar` confirms the price, as for any commodity row.
   - Refusals of the quantity (empty, no offers, quantity not aligned) are toasts.
2. **Ask Mode (`ahGoblinMode == false`, `ahAskMode == true`, default):**
   - Every purchase asks in the **`Confirmar compra` modal**, even without a warning. Its message is the question
     (item, quantity, total); its title names the warning, when one applies (see "Safe-buy guard").
   - A **commodity** row sends `StartCommoditiesPurchase` from the physical click; when the quote arrives the modal opens
     with the **quoted total**. The purchase completes only when the modal is confirmed (`ConfirmCommoditiesPurchase` runs
     inside the modal's physical `OnClick`). Cancelling the modal drops the quote and buys nothing. There is no second
     click on the row. A quote above the hard ceiling, or for another quantity, closes the modal as a cancel, marks the
     list stale and shows the price-changed toast; the higher total is never offered.
   - A **non-commodity** row (single item auction) opens the modal first: the purchase starts only after it is confirmed. The
    modal runs the confirmation **before** it hides, as Blizzard's own dialogs do: the client blocks a `PlaceBid` sent after the
    clicked button is hidden (#233).
   - The quantity refusals `qty_required`, `qty_zero` and `no_offers` are modals; the others are toasts.
   - A sniper lot is always asked in the modal.
3. **Changing the mode** (`CONFIG_CHANGED` of `ahAskMode` or `ahGoblinMode`): a waiting quote, or an open Ask Mode modal,
   that was asked under the other mode is reset (its row goes idle, the modal closes as a cancel). Nothing is bought.
   A value written again unchanged resets nothing.

### Synchronous hardware-event execution (zero `ADDON_ACTION_FORBIDDEN`)

- **Every Auction House API call that starts or completes a purchase happens synchronously inside the
  physical `OnClick` that the user pressed.** This applies to the `Confirmar` click of the Agio modal
  (Ask Mode) and the `Confirmar` click of the row button (Quick).
- **No deferred purchase.** The addon never calls `StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`,
  `PlaceAuctionBid` or `C_AuctionHouse.PlaceBid` from a `C_Timer.After` callback, an `OnUpdate`, an
  `OnEvent`/`COMMODITY_PRICE_UPDATED` handler or any other non-hardware context. The modal's accepted
  confirmation either performs the call in that same `OnClick` or arms the row button so the closing
  physical click performs it.
- **Ask Mode + commodity (explicit):** the row's physical click performs the first step
  (`StartCommoditiesPurchase`); the modal that opens with the quote performs the completion
  (`ConfirmCommoditiesPurchase`) inside its own `OnClick`. The automatic confirmation from the
  `COMMODITY_PRICE_UPDATED` callback (`autoConfirm`) is forbidden, because that callback is not a hardware event and
  the client raises `"No se ha podido realizar la acción debido a un addon"` / `ADDON_ACTION_FORBIDDEN`.
  The addon logs `ADDON_ACTION_FORBIDDEN` / `ADDON_ACTION_BLOCKED` (addon and function name) as a warn entry so a
  blocked call is never silent.
- **No protected-frame mutation.** The addon never shows, hides, moves, resizes or re-anchors Blizzard's
  protected Auction House frames/buttons around a purchase, and never toggles the native frame to buy.
- The confirmation state waits for the server quote with the plain `Comprar` -> `Confirmar` label swap;
  a quote that is rejected (price above the ceiling, unavailable, index desync) restores the plain label
  and clears the pending state instead of confirming.
- **A blocked call ends the purchase at once.** The client reports `ADDON_ACTION_BLOCKED` inside the blocked call, with the module
  that made it (`Agio_AH` or `Agio`). The purchase is stored as pending before the call, so the report finds it: the row goes
  idle, nothing is bought and one toast says so. No purchase waits for the safety timeout after a block.
- The busy flag is cleared on every terminal event, on the safety timeout and on any rejection; a
  subsequent click is never swallowed by a stale busy state.
- **Gold check before every send.** `Agio.AH.Buy` compares the player's gold (`Agio.Money.CanAfford`, which never refuses an
  unreadable balance) with the total of the purchase before the call: the list's ceiling total before
  `StartCommoditiesPurchase`, the quoted total before `ConfirmCommoditiesPurchase`, and the buyout before `PlaceBid`. A
  purchase the player cannot pay is not sent and raises no busy flag: the refusal is `not_enough_gold`, logged as
  `warn buy.refused` with its `stage`, `total` and `have`, and shown as one warn toast (`No tienes suficiente oro` /
  `You do not have enough gold`).
- **Confirm timeout.** A confirm that gets no result releases the busy flag after the same 5 s safety timeout
  (`Gate.AH_BUSY_TIMEOUT`), logs `warn buy.timeout` with `stage = confirm`, and the caller shows the unconfirmed toast
  once. A quote without an answer keeps `buy.unconfirmed`.
- **A ready quote waits for the click without a time limit.** When `COMMODITY_PRICE_UPDATED` delivers a
  quote within the ceiling, `Agio.AH.Buy.HandleCommodityPrice` releases the busy flag and logs
  `commodity.ready`; the armed `Confirmar` button then waits for the player's physical click, because the
  5 s safety timeout only guards a request that is still waiting for the server. The quote expires on the
  server side (`COMMODITY_PRICE_UNAVAILABLE` restores the plain `Comprar`). `Agio.AH.Buy.ConfirmCommodity` raises
  the busy flag again for the real request. A request that never receives a quote still times out after
  5 s, logs the `busy.timeout` warning and releases the button. Guarded by `tests/ah_buy_rules.lua`.

- **Client-queued purchases (no `WAITING_READY`, no confirm parking).** Purchase requests (`bid` and `commodity`, both
  start and confirm) are never refused or parked by Agio for the client's throttle: WoW's client queues them
  (`AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED`, logged at `info`) and sends them when ready. `WAITING_READY` and purchase
  confirm parking are removed. Only one purchase can be in flight at a time (the busy flag still refuses a concurrent
  purchase as `busy`), and a purchase in flight holds the throttle against browsing queries (`Gate.BeginPurchaseHold`). If
  the client queue is full and emits `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED`, the purchase in flight fails with refusal
  `dropped` (`warn`), clears its pending state back to `IDLE`, and shows one toast (kind `warn`). A Sniper
  purchase always ends its buy state: every accepted click that starts or confirms a purchase registers its end callback
  and each one runs exactly once (`BuyCoordinator` attempt ends), so begin and end stay paired; the scan stays paused
  until the player presses `Reanudar`.
- **Won auction / index desync:** winning an auction can shift the client's result list under a cached index and raise
  the price-change alert. `Agio.AH.Buy` drops the pending buy queue at once (`ClearPendingBuyQueue`), shows one toast
  (`El precio cambió.`) and marks the list on screen as stale (see "Navigation versus purchases"). Nothing refreshes the
  list by itself. The technical detail stays in `Agio.Log`.
- `tests/ah_buy_rules.lua` covers stackability, per-row versus cheapest-first purchase, quantity rules, the
  Sniper isolation and the price checks. `tests/ah_buy_mode_parity.lua` runs the same scenarios in Ask Mode and Quick
  and compares them (only the confirmation differs). `tests/ah_buy_stacks.lua` covers the Stack unit and
  `tests/ah_buy_max.lua` the Max unit, the pills and the rows that have no quantity. A source test
  asserts that no purchase API is called from a timer/event handler and that no `minBid` reaches the purchase call.

## Sell tab: resizing the view

- A vertical or horizontal resize of the Auction House, in either direction, lays the Sell tab's bag list and competition
  table out at once, without changing tabs. Shrinking and enlarging again gives the same layout as opening at that
  size, also after a text size change (`uiFontOffset`).
- The bag list redraws its row texts when its width changes as well as when the number of visible rows changes. The
  extra partly visible row stays clipped by its box.
- The competition card follows the height of its column as well as its width. The card and its rows box keep the table
  head plus at least two whole rows; when the room is smaller than the prototype's 250 px the card shrinks to the room
  down to that minimum, and below it the card keeps that minimum and the column clips its bottom. The card never covers
  the posting box and the rows box never has a negative height. At the minimum window size (900 x 560) and the default
  text size the card fits inside the column.
- The posting row keeps its one-line behaviour: it wraps only as the last resort when it cannot fit.

## Auction House views: resizing and text size

- A text size change re-places the page heading of the Buy and Sniper views, so the columns below it move down and never sit under it.
- In My Auctions, a width change or a text size change cuts the row names again to their column at once, and no server request is sent. A height change redraws only when it changes the number of visible rows.
- The open suggestions of the buy lists window cut their names again when the window width or the text size changes, without running a new search. A change that leaves both alone redraws nothing.

## Sell tab: quick sell and non-stackable items

- The price is a gold amount field (see docs/spec/01, "Money inputs"); the net line under the posting strip updates on every
  keystroke.
- The 2-click fast flow is unchanged: a normal click on a competition row copies its exact price (zero automatic undercut) and `Publicar` posts immediately.
- The competition Flip advisor (green bar above the rows) is **informational only**: it shows the green batch it refers to (`uds`, `lotes`, `gasto`, `ganancia`) and has **no buttons and no quantity field**. The old `Comprar todo`, `Comprar cant.`, the advisor `X` and the `COMPETENCIA` quantity cap are gone; the posting quantity keeps its own field in the publish strip.
- The radar is cleared by the middle click on the same row (toggle). In Goblin Mode the row `Comprar` buys **only the green radar batch** (profitable units up to the margin cut), so clicking the target row never buys it above the ceiling; without a radar target it buys that row's lot.
- Row `Comprar` on a competition row buys that row's own stack and follows the same mode hierarchy as the Buy tab:
  Ask Mode opens the `Confirmar compra` modal and Quick (Goblin Mode) confirms in the button.
- The competition-row paint mode is not a preference: a left click always paints the single clicked row (blue). The old `ahRowPaintSell` preference (range paint `single` / `down` / `up`) is not part of the addon. Non-stackable items keep the single-row behaviour.
- Middle click on a competition row marks the Flip Radar of that tab in both modes (Ask Mode and Quick); it never buys. There is no independent `ahMiddleClickRadar` toggle any more: the preference and its configuration control are gone.
- **Posting quantity opens on the whole bag, up to the client's limit.** Selecting a bag item fills `Cant` with
  `SellPlanner.PostDefaultQty`: `min(bagQty, cap)` for a stackable item, where `cap` is the largest quantity the client
  allows for that bag slot (see below), and `1` for a non-stackable item (`maxStack == 1`). `bagQty` is the sum of **every**
  stack of that item in the bags (see "Bag scan"). One click on `Publicar` posts up to that cap; a larger stack is posted in
  parts, one part per click.
- **The cap is the client's own count; 500 is only the fallback.** `Agio.AH.Post.AvailableCap(bag, slot)` returns
  `C_AuctionHouse.GetAvailablePostCount` for the slot (the commodity total across the bags, or the item's count). When the
  client does not report it (the function is missing or returns no number) the fallback is `Agio.AH.Post.MAX_POST_QTY`, which
  is `500`. The cap is enforced twice:
  1. **Sell tab:** `SellPlanner.ClampPostQty(item, typed)` is the only function that decides how many units a posting
     carries: a non-stackable item gives `1`; otherwise `max(1, min(floor(typed), bagQty, MaxPostQty(item)))`; an item
     auction (`isCommodity == false`) with a known `slotQty` is also bounded by that slot's stack, because `PostItem` only
     takes the item at the slot. `PostQty()`, the `Máx` button and the default all go through it, and a typed value above
     the clamp is rewritten in the `Cant` box to the clamped value before `Publicar` posts exactly that number.
  2. **Core guard:** `Agio.AH.Post.PostFromBag` clamps `qty` again, whatever the caller sends, to a whole number of at least
     `1` and at most the cap of the slot (and, for a non-commodity, the slot stack). When the cap is below `1` nothing is
     sent (`warn ah.post post.unavailable`, reason `no_available`). A clamped value logs `warn ah.post post.qty.clamped`
     with `requested`, `applied` and `capSource` (`client` or `fallback`).

  The deposit, the posting call, the logs and `Accounting.RecordPost` all use the applied quantity.
  `SellPlanner.MaxPostQty(item)` returns the live cap, or `Agio.AH.Post.MAX_POST_QTY` when there is no live count.

- **One click, one posting message.** `Publicar` sends the clamped quantity in a single `PostCommodity` / `PostItem`
  message. There are no automatic batches: a stack above the cap is posted in parts, one part per `Publicar` click. Once a
  part is confirmed, the same item stays selected with its price and its competition as they were, and `Cant` on what is
  left: another click on `Publicar` posts the next part.
- **Commodity unit price.** A commodity's unit price is whole silver unless the client accepts copper
  (`C_AuctionHouse.SupportsCopperValues`). Otherwise `Post.RoundCommodityPrice` rounds it up to the next multiple of
  100 copper (never below 100) before the call, and `info ah.post post.price.rounded` logs the change.
- **Attempt log.** Every client call of a posting is logged (`info ah.post post.attempt`) with its exact arguments
  (quantity, unit price, duration index and hours, the commodity flag, the live count) and the client's answer (`ok`,
  `needsConfirmation`), each with its Lua type.
- **A posting is sent only inside a physical click** (`Publicar`, or its second click once the NPC-pays-more warning is armed),
  never from a `C_Timer`, an `OnUpdate` or an event handler: the client blocks it (`ADDON_ACTION_BLOCKED`). If the
  auction house is busy or throttled at that click, nothing is sent and the existing throttled refusal is shown;
  the player clicks `Publicar` again.
- **Selection sets the default; a typed quantity lasts only while the item stays selected.** Every selection
  of a bag item sets `Cant` to `PostDefaultQty`: a click (including a click on the row already selected), the
  selection of the next item once a posted item is sold out (see "Sell tab: selection after a posting") and the list
  refreshing onto another item. A part of a stack still in the bags keeps its `Cant` (see that section).
  The typed value is not remembered per item: switching to another item and back shows that item's maximum
  again. A bag refresh of the same item never overwrites the typed value. `Máx` (`ClampPostQty(item, math.huge)`)
  sets the same maximum.
- **Empty box.** An empty `Cant` box posts one unit, because the posting quantity falls back to `1` when the box
  holds no number. This is the current behaviour; it is not a confirmed requirement (see "Open points").
- **Bag scan (`Agio.AH.Post.ScanSellableBags`).** It visits bags `0` to `Agio.AH.Api.LastBagIndex()`
  (`NUM_TOTAL_EQUIPPED_BAG_SLOTS`, raised to `Enum.BagIndex.ReagentBag` when that is a larger number, else 4), which includes the reagent bag; skips bound items and items that
  `IsSellItemValid` rejects; sums `stackCount` over all stacks of the same item into `bagQty`; and records
  `slotQty`, the stack of the first slot found (the slot `PostFromBag` posts from).
- A non-stackable item (`maxStack == 1`) always uses a single-row selection, posts exactly one unit per
  auction (`BuyValidation.IsNonStackable` + `PostQty`) and hides the `Máx` shortcut.

## Sell tab: hidden items

- **Hiding.** Each bag row of the Sell tab has a hide icon at its right edge (`Agio.Kit.CreateIgnoreButton`, the icon of every
  hide action; its tooltip reads `Ocultar este objeto` / `Hide this item`). A click hides the item from the bag list and saves
  it for the account (`Agio.Config.HideSellItem`).
- **Undo.** Right after a hide, the left column shows the banner `Ocultado: <name>` / `Hidden: <name>` with an **Undo** button
  (`Deshacer` / `Undo`). It stays for two seconds and restores that item only.
- **Hidden list.** The toggle at the top right of the left column, `Ocultos (N)` / `Hidden (N)`, shows the hidden items in
  place of the bag list. Each row has the item icon, its name and a **Restore** button (`Restaurar`, `Agio.Config.UnhideSellItem`).
  The newest hidden item is first. The header reads `OCULTOS EN VENTA` / `HIDDEN FROM SALE`, and an empty list reads
  `No hidden items.` While the hidden list shows, the sort toggles of the bag list are hidden.
- **Back.** The bar above the hidden list has **Back** (`Volver`) on the right: it returns to the bag list. Items are restored
  one by one, and restoring one keeps the hidden list on screen. No list of the addon has a restore-all control (owner,
  2026-12-24).
- **Storage.** The list is in the account's saved data (`ahHiddenSellItems` in `AgioDB`), keyed by item ID, with the item name and
  the time it was hidden. Hidden items are state: the configuration window's reset does not change them.

## Sell tab: items locked in the bags

- An item locked in the bags (`bagLocked`, the client's lock of its slot) is drawn in grey (the row at 55 % alpha), has a padlock
  (`lock` icon) in the place of the hide icon, and its tooltip reads `Bloqueado en bolsa — quita el candado desde la bolsa` (en:
  `Locked in bag — unlock it from your bag`). A click on its row does nothing: it cannot be selected or posted.
- Locked rows are listed after the marked rows (`SellPlanner.MarkedLast`). An automatic selection never lands on one.

## Sell tab: NPC marks on the sell list

- **Marking.** Every time the sell list is built (the Sell tab opens, and each rebuild of the bag list), each item is checked
  with the rule of the posting warning below (`PriceEngine.VendorVsAuction`, read through `SellView`'s vendor rule). The
  price is its cheapest offer or the price read in this visit, else the latest lowest known of the open house, else the market
  price, and the units are those of its default posting, at the duration on screen: a change of duration checks the marks again. The price is the same for a row that is selected and one that is not: a
  selection whose answer is still awaited does not change the mark. An item the NPC pays more for is **marked**. The check only reads prices the addon already has: no
  auction house request is sent per row. An item without a known price is not marked.
- **Red tag.** A marked row shows the red tag `NPC` (en: `NPC`) in the skin's red token, between its name and its held
  count. Unmarked rows show no tag.
- **Order.** Marked items go last in the list, after every unmarked one, in any order of the menu and in either direction. The
  marked ones keep that order among themselves. Only the items locked in the bags come after them.
- **Selection.** An automatic selection never lands on a marked item while an unmarked one is left: the first draw, a
  selected item that sold out (the next row, or the nearest unmarked row before it) and the selection after a posting. A
  marked item is selected only by a click on its row, or when only marked items remain.
  A stack still in the bags keeps its own row.
- **Still postable.** A marked item can be selected and posted like any other row. Its Publicar click follows the warning
  below: the first click arms `Confirmar`, the second one posts.
- **Logs.** Each list build writes one `debug` line, `sell.npc_marked` (`ah.sell`), with `marked` and `total`.
- Pure rules: `SellPlanner.NpcMarked`. Covered offline by
  `tests/ah_sell_npc_mark.lua`.

## Sell tab: publishing when the NPC pays more

- **Red line.** While the NPC pays more than the auction for the posting in front of the player (the same rule, at the price and
  the units on screen), the net line under the posting strip ends with the red line `Al vender al NPC ganas <X> más` (en:
  `Selling to the NPC pays you <X> more`), where `<X>` is the difference in money. It shows without a click and goes when the rule no
  longer holds.
- **What the auction leaves.** The price of the units, minus the fee, minus the deposit of that posting (its units and its
  duration). A unit price whose fee does not reach 1 copper (under 20c at 5 %) pays no fee, however many units are posted
  (`Money.PostingNet`); the fee and the net of the posting box follow the same rule. The `Neto` of the box leaves the deposit out:
  it has its own figure beside it. A deposit the client does not tell counts as nothing and reads `—`. The price is the one
  that is really posted: a commodity's is rounded up to whole silver when the client takes no copper.
- If an NPC would pay more than the auction leaves (`PriceEngine.VendorVsAuction`), the first click on
  `Publicar` posts nothing. It shows the warning as a toast (kind `warn`, `ah.sell_npc_pays_more`, es/en, with the vendor
  total and the auction net) and arms the button, whose label becomes `Confirmar` (`post.npc_warn.armed`).
- The second physical click on the armed button posts exactly what was armed (same item, units, unit price and duration).
  It is never queued or retried by a timer: if the Auction House is busy or throttled at that click, nothing is sent, the
  busy or throttled refusal toast is shown, and the player clicks `Publicar` again. A change of the item, the units, the
  price or the duration disarms the warning (`post.npc_warn.disarmed`); so does hiding the view or closing the Auction House.
  A posting already pending is refused at once.

## Selected item: known offers first (Buy and Sell)

When an item is selected, the offers the house already knows paint before the item's search answers. The search is
still sent, and its answer replaces the offers on screen. `Agio.AH.Query.KnownOffers` reads the known offers without
sending a request, from two sources in this order:

1. **Client (`source` `client`):** the client's own cached results of the item (`C_AuctionHouse.HasSearchResults`,
   read through `Api.HasSearchResults`), read with `GetSearchOffers`. When the client cannot tell (the call is missing or
   does not return a boolean), this step is skipped.
2. **Agio (`source` `agio`):** the last answer the Buy or Sell view read for the same item key in this Auction House
   visit (`Query.RememberOffers`, stored as a copy). `AUCTION_HOUSE_CLOSED` clears these answers (`Query.ForgetAnswers`).

With neither source, nothing is painted (`source` `none`). Each check logs `offers.known` (info, `ah.buy` or `ah.sell`)
with the source and the number of offers.

- **Buy (Comprar).** A selection that searches (`skipSearch` off) paints the known offers before the search goes out.
  While known offers are on screen, the footer's loading label reads "Updating..." (es "Actualizando..."). It does not
  cover the offer grid. With no known offers, the view shows the "Loading offers..." label (es "Cargando ofertas...")
  as before. Either label hides after 4 s, or when the answer arrives, whichever comes first; the offers stay.
- **Nobody sells it.** The client may send no answer at all to a search of an item that has no auctions, and its price query
  may still name an item whose last auction is gone (#234). So the wait of the Buy tab always ends (`OfferCheck`):
  - A search with no answer 0.5 s after it was sent (a normal answer takes about 0.3 s), with no known offers on screen: the
    loading label ends and the grid says "No hay cotización. Esperando una nueva..." (en: "There is no quote. Waiting for a
    new one..."). An answer that arrives later, at any moment, replaces the note.
  - A search with no answer 1 s after it was sent is checked with a price query of that single item (`Query.SearchItemKeys`,
    through the gate). Every search is checked, also a second one of the same item. It works the same in every auction house.
  - The check answers without the item: the item has no offers. The loading label ends, the offer grid says "Nadie vende este
    objeto ahora." (en: "Nobody sells this item right now."), and the absence is recorded for the open house as an empty search
    answer is (`Query.RecordSearchAbsent`, see "Search answers" in `02-HISTORY365-MARKET-PROVIDER.md`).
  - The check answers with the item: the item is searched once more, for the last time. That search sends no other price query.
  - The check has no answer in 4 s, or the last search has none in 4 s: nothing is recorded, because no answer is not a proof. The loading label ends and the
    grid says "La subasta no respondió. Pulsa R para intentar de nuevo." (en: "The auction house did not answer. Press R to try
    again.").
  - `Query.SearchItem` asks for the item's info (`GetItemKeyInfo`) before it searches: the client may ignore the search of an
    item it has not cached.
  - A new selection or the Auction House closing cancels the check. An empty search answer shows the first message at once.
- **Sell (Vender).** Every pick of a bag row (a click, `auto`, `bag`, `post` or `show`) paints the known offers before the
  competition search goes out. When some are known and the search is sent or parked, the footer's loading label reads
  "Updating...". It is not shown when the search is skipped (the tab hidden, the item already listed or pending). The
  label is cleared by the answer, by the view hiding, by the Auction House closing or after 4 s, and only when this tab
  set it. The price box is set to the lowest price for sale (see **Lowest price for sale** below)
  unless the player has typed a price for the item. The flag is reset on every bag pick and when the post bar hides.
- **Lowest price for sale (#160).** The price box opens on the lowest price for sale of the item, the player's own lots
  included, by unit price (a stack's total is never the price), and only among the offers of the item's own variant (level
  and suffix). No undercut and no rounding: the price is that offer's exact unit price. The rule is `SellPlanner.CheapestUnit`
  and `SellPlanner.OpeningPrice`. While the answer is on its way the box shows the lowest price known in the visit; when the
  answer is in with no offer, the market price; with no market price, the last lowest known of the visit, then the list's own
  price. A price typed by the player is never replaced by an answer; a row click on the competition list copies its exact
  price. The vendor warning (`Confirmar`, the NPC tag) does not move the box: it is the second step on Publicar. The
  `Tu precio` line marks where the posting lands in the competition list and slides there (0.22 s) when a row is clicked.
  Publicar's tooltip shows its reason only while it is disabled. Nothing is shown on the bag icons or the quantities.
- **Posting feedback (#256, #172).** An accepted posting flies a copy of its bag icon (32 px) to `Mis Subastas` in 0.95 s.
  The copy grows from 1 to 1.5 while it lifts off its start (the first 16 % of the flight), then travels on a quadratic curve
  from its start to the entry, with its control point raised by the smaller of 120 px and a quarter of the distance, and
  shrinks from 1.5 to 0.7. It is fully opaque until 92 % of the flight and then fades out. Three copies trail it: each shows
  the flight 0.05, 0.10 and 0.15 of the flight earlier, at 45, 30 and 15 % of the copy's alpha, and each is hidden while it is
  still in the lift. The flight ends when the copies go back to the pool; there is no landing jump or gold light (removed by
  the owner on 2026-12-28). When the flight ends, the Auction House window is shown and the "Mis subastas" tab is not the open one,
  the entry blinks until the player opens that tab or closes the Auction House: `Motion.SetAttention` with `part = "text"` on the
  entry's label (the attention blink of `docs/spec/01-CORE-API.md`; the label keeps its colour, and no second `FontString`,
  texture or animation group is made). A later landing while the mark is on changes nothing. The landing reaches the window
  through `SaleMotion.SetLanded`, and `AHFrame` owns the mark (`SyncSaleMark`, `ClearSaleMark`). In `side`/`rail` the flight
  targets `navBar:ButtonFor("auctions")` (or its counter when shown, falling back to `navBar`), and in `tabs` (the default) it
  targets `tabButtons["auctions"]` (falling back to `tabRow`). The mark sits on the entry's visible `_label`; when there is
  no visible label (the bar fallback, or a rail entry without one) the whole entry blinks instead. Nothing flies with the
  animations off, so no mark is made; the mark stops while the entry is hidden and is gone when its tab opens or the window
  closes (see `design/DECISIONS.md`, Animations).
- **Live sale notice (#172).** When `CHAT_MSG_SYSTEM` matches `ERR_AUCTION_SOLD_S`, `OwnedAuctions` emits `AH_AUCTION_SOLD`
  (`{ name = item }`) and `SaleNotice` shows a live sale toast (sales within 1.0 s make one toast). `AH_SALE_RECORDED` shows the
  exact-net gold toast when the sale mail is collected in Accounting. Both notices stay 5.5 s on screen, with the same width and
  place. Their coin is 22 px and pops from 0.2 to 1.35 (first 60 %, ease-out) and back to 1 (last 40 %, smoothstep) in 0.4 s. A
  light band 6 px wide crosses the coin twice, 0.6 s each, the second one starting 0.5 s after the first ends. Six small coins (10 px) leave the coin's centre together, travel
  out (ease-out) in 0.9 s to fixed offsets (x right, y up): (-34,20), (-18,34), (0,42), (18,36), (36,24), (52,12). They shrink to
  0.6 and stay opaque until 60 % of their travel, then fade out; they are not clipped by the notice. The exact-gold notice
  counts its amount from 0 up to the exact total in 1.2 s (ease-out) and ends on it. A sale that joins an open notice changes
  its text and plays the pop and the burst again. With the animations off, or in QA, the final state shows at once and nothing
  moves.

### Player searches go first

A player request that the client refuses (throttled, or a purchase or posting in flight) waits in the gate's one user
slot (see "Navigation versus purchases"). While that request waits, the background queries are refused as busy at once and
are not sent (`Gate.CanSend`, log `request.yielded`, info, `ah.gate`):

- the Sniper's category pages and its item searches (`sniper`), which the Sniper waits on and sends again;
- the price refresh's batches (`refresh`, also the Sniper's key batches), which the refresh retries.

The player's request is sent first when the client is ready. A waiting automatic request does not make a background query
yield. The purchase hold refuses the same queries (see "Purchase priority on the auction throttle").

## Navigation versus purchases (throttle and busy)

- A navigation request (selecting an item, the `R` key or the `Actualizar ofertas` button, the price refresh batches, the Sniper refresh) never shows
  a refusal toast. `R` runs at once, with no cooldown. A request the client is not ready for (throttled, or a purchase
  or posting in flight) is parked in the one user slot of `Agio.AH.Gate` (`Gate.ParkUser`): a newer request replaces it,
  it is sent on `AH_THROTTLE_READY`, when the busy flag ends, or on the 0.25 s poll, and it is dropped after 8 s with its
  reason. Parked requests are logged under `ah.gate`.
- **No automatic refresh in the Buy tab, except after a confirmed purchase.** No refresh after a price change, a vanished offer or a failed purchase, and no background queue or quiet window. The one automatic reload is the one after a confirmed purchase (next bullet). The automatic queries of the Sell tab and of Mis Subastas are unchanged.
- **Reload after a confirmed purchase (`AH_PURCHASE_SUCCEEDED`).** `Agio.AH.Buy` (`Agio/Adapters/AH/AuctionBuyService.lua`) emits it only for a purchase that Agio started and the client confirmed: `COMMODITY_PURCHASE_SUCCEEDED`, or `AUCTION_HOUSE_PURCHASE_COMPLETED` naming the bought auction. A failure, a refusal or a cancel emits nothing, so the red blink stays. The Buy list reloads the item when it is the item on screen. The Sell list reloads when the purchase is of its selected item, whether it came from the competition list or from the Buy tab. Each list reloads that item once, `Buy.RELOAD_DELAY_SEC` (0.5 s) after the first success; successes that arrive together make one reload, and the latest item wins. The reload is a normal search: while a purchase confirm is parked, the search waits behind it. A reload runs only while the list is on screen and the Auction House is open, is dropped when the Auction House closes (`AH_CLOSED`), and logs `purchase.reload` (info) when it is sent.
- **What `R` refreshes:** in Comprar (every list) and in Vender, `R` searches only the selected
  item's offers, the list used to buy fast; with no item selected it does nothing. Its answer does exactly three things:
  it reloads the offers grid of that item, updates that one item's price in its row of the left-side list (its cheapest
  live offer; Comprar only, the Vender left side is the bags and has no price row), and stores that price as the item's latest price (see spec 02, `RecordLiveMin`), so the tooltip and every
  Auction House list show it and it is still there after the Auction House is closed (ESC or X). `R` never refreshes
  the rest of the left-side lists: no other row is searched or re-read (the list price refresh does that, on its own click). Sniper refreshes the Sniper view; Mis Subastas refreshes its own view. Nothing is
  refreshed after the Auction House closes. `R` works while a Full Scan runs.
- **`R` stops everything first.** Before it refreshes, `R` (key and the `Actualizar ofertas` button, `Agio.AH.Refresh.RequestRefresh`) stops the work
  in flight: the purchase waiting for the player (Goblin `Confirmar`, the Ask Mode modal, closed as a cancel, and the
  Sniper lot; a commodity purchase the client holds is cancelled with `CancelCommoditiesPurchase`), the posting waiting for
  its confirmation (`Post.CancelPending`, the Sell button leaves `Confirmar`) and the gate's parked and held requests, busy flag and purchase
  hold (`Gate.StopAll`). A request already sent is not undone: its answer still settles it. One `info ah.refresh
refresh.stop_all` line records what was stopped. No toast.
- **Stale list.** The list on screen is marked stale (`AH_LIST_STALE`) when a price changed, an offer is gone, a confirm
  failed (an event or a local call failure), the index desynced, a game error happened during a purchase, or a purchase
  is unconfirmed. The `Actualizar ofertas` button above the Comprar offers then blinks in the skin's red token (static
  when animations are off) and stops on `AH_LIST_FRESH`: when the results of the selected item arrive, or when the
  Auction House closes. Purchase toasts state only the fact (`La compra falló.`, `El precio cambió.`).
- **Client messages behind a stale list.** The won-auction system message (`ERR_AUCTION_WON_S`) is remembered for 15 s. The client's unavailable-offer alert (`AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE`), when a won auction was seen in those 15 s and no purchase is pending, marks the list stale (the offers refresh button blinks) and shows the index-desync toast, at most once per 5 s. Both texts are matched through `Agio.Strings.ClientPattern`, so they work in any client language.
- Only a purchase tells the player about a refusal (toast with its severity) and a purchase is never retried.
- The row button of a Goblin sweep shows `Confirmar` on the clicked row: the sweep offer carries the clicked
  row's offer key as `stateKey`, and `OfferGrid` renders the button state from it (the Sell tab does the same).

## Purchase priority on the auction throttle

- **Hold.** A purchase holds the auction throttle for itself from its first request until its result or its cancel
  (`Gate.BeginPurchaseHold`, called by `Agio/Adapters/AH/AuctionBuyService.lua`). The kinds are `commodity` (the
  start of a commodity purchase), `bid` (a single auction), `confirm` (the commodity confirm) and `quote` (a commodity price
  waits for its Confirmar click). A quote holds for `Gate.PURCHASE_QUOTE_HOLD_SECONDS` (10 s) at most, then the hold ends
  with `window_timeout`, so a quote nobody confirms cannot block the searches for long.
- **Held queries.** While a hold is on, the browsing queries `search`, `browse`, `favorites`, `owned`, `fullscan`,
  `sniper` and `refresh` (the price refresh's batches) are refused as busy (`Gate.CanSend`) and parked. `bid`, `commodity`, `post` and `cancel` are not held.
- **Confirm first.** A browsing query that waits behind a parked purchase confirm is held (one held query, the latest one
  wins) and is sent right after the confirm goes out, never before it.
- **Full Scan.** A Full Scan start during a hold is refused as busy (`Gate.PurchaseHoldRefusal("fullscan")`, checked by
  `Data/AuctionScanner.lua`) and sends no replicate request.
- **Sniper.** The Sniper's next page refused by the hold is parked in the gate as an automatic request and sent once after
  the hold ends. Pause or Stop cancels the wait (`CancelParkedPage`), and the page is never sent. The gate has one park slot
  shared with the player's request: a player search asked during a hold replaces the parked Sniper page. The page is then
  dropped (`browse.page_dropped`) and the category ends with the results it has.
- **End of a hold.** `result`, `cancelled`, `busy_timeout`, `game_error`, `offer_gone`, `price_exceeded`, `unaffordable`,
  `call_failed` or `window_timeout`.
- **Logs.** `buy.priority.hold` (info) when a purchase starts holding; `request.deferred_for_buy` (info) with the request kind,
  its reason, the purchase kind and `heldSec`; `buy.priority.released` (info, warn on `window_timeout`) with the kind, the
  reason and `heldSec`.

## Empty states (no invented rows)

- **Sell competition block.** While no bag item is selected, the block shows the centred text `Selecciona un objeto de tus
bolsas` / `Select an item from your bags` (`sell_pick_item`). Selecting an item hides it. The competition grid ends with
  the Comprar button as its last column, as in Buy (54 px compact, 60 px otherwise).
- **Price chart (side panel).** With no item selected, the chart panel shows the centred text `Selecciona un objeto para ver
su historial de precios` / `Select an item to see its price history` (`chart_pick_item`) in place of the chart. The chart
  never keeps the item the previous tab left behind. The panel stays visible; its tab decides that. The `Pedir historial` /
  `Request history` row sits under the chart's marks and shows only for an item with no downloaded history of its own
  (`PriceEngine.HasPricebookHistory` is false), while Agio Sync is active (`Agio.Sync.IsPresent()`) and its history does not
  already cover every item. Otherwise the row, its button and its status hide and leave no empty place. The saved requests
  (`Agio.HistoryWanted`) are not changed.
- **Chart ranges.** `1D` plots 24 hourly slots ending with the current hour and `7D` plots 28 six-hour buckets aligned to
  local 00, 06, 12 and 18 (`Agio.PriceEngine.BuildHourlySeries`, see `docs/spec/02-HISTORY365-MARKET-PROVIDER.md`). A slot with no
  real reading is a gap: the curve breaks there and is not interpolated. An isolated reading between gaps is drawn as a short mark.
- **Historical line (`14D` to `90D`).** Every day of a daily range has a historical average (`Histórico` / `Historical`, the
  `longTerm` line). A day keeps the `longTerm` stored for it. A day without one gets the median of the daily prices of the 60
  days that end on it: the daily price of a day is its typical, else its lowest, and the median is the middle value, or the
  mean of the two middle values rounded to the copper. Only days with a reading count, so the window never reaches before
  the item's first reading, and a day with no known price up to it has no average. The medians come from the `90D` series, so
  a day has the same value in `14D`, `30D`, `60D` and `90D`. With fewer than two days with a reading, the chart keeps its
  reference line (the item's `longTerm`). `1D` and `7D` keep their rule: when fewer than two points carry a stored `longTerm`, the
  line is a moving average of up to 5 prices (the typical, else the lowest). The chart works on copies: the series of `Agio.PriceEngine` is never changed.
- **Chart period.** The chart period is chosen with the minimal picker (`Theme.Choice.CreateMinimalPicker`): `Periodo`
  with the current range as underlined text and a chevron, opening a menu headed `Periodo`. The six ranges are
  `Último día`, `Últimos 7 días`, `Últimos 14 días`, `Últimos 30 días`, `Últimos 60 días` and `Últimos 90 días` (en:
  `Last day`, `Last 7 days`, ..., `Last 90 days`); there is no row of period buttons. A range longer than
  `priceDownload.historyRange` is marked `Sin historial` / `No history` in the menu; choosing it shows an info toast
  `<range>: No descargado: cámbialo en Configuración > Datos > Historial de precios.` (where to enable it) and keeps the
  current range. When the current range is no longer downloaded, the chart moves to the longest downloaded one.
- **Sniper texts.** The status texts (`sniper_status_*`, `sniper_pause_group`, ...), the buttons `Iniciar Sniper`,
  `Reanudar` and `Limpiar`, and the empty text (`Pulsa «Iniciar Sniper» para buscar ofertas por debajo del mercado` /
  `Press «Start Sniper» to look for offers below the market`) are i18n keys with es and en texts. The Spanish texts are
  unchanged.

## Full Scan in the window (status bar, button, notices)

- A Full Scan does not cover the window. While it runs the tabs, the content, `R`, the searches and an open Ask
  confirmation keep working; a tab switch is never refused. The only pause the scanner applies is its own: it waits while a
  purchase or a posting is in flight, or while the character is in combat (`ShouldPauseFullScan`).
- Its status shows in the window's bottom **progress slot** (`ahLoadingBar`, right of the Full Scan button and left of the
  fixed gold slot). The slot width depends only on the strip's width; the bar fills up to 240 px of it and its label is
  cut with `…` to fit the bar, so a longer or shorter status text never moves the button or the gold. Below 60 px of slot
  the bar hides rather than overlap the gold slot. The texts and the bar view are built by
  `Agio_AH/UI/FullScanStatus.lua` (`BarView`) from the scanner status; `AHFrame` applies them.
- While the scanner status is not `idle` the bar shows the scan, and the scan takes the bar before a search loading. When the
  status is `idle` the bar shows the search loading while a search is still loading. At rest, with no scan and no search,
  while the Agio Sync app runs it shows `SYNC` and the age of its prices of the open house: the time since the last sync, or since
  the end of the newest price's hour when that is older (a price names only its hour). `SYNC` is green and still under 30 minutes,
  yellow and blinking from 30 to 40, red and blinking after 40; the age is read again every 30 seconds while the window is open.
  With the app closed, or without prices of that house, it shows `Último escaneo: <age>` (en: `Last scan: <age>`), the age of the player's last Full Scan of the open house written
  as the side panel writes ages (minutes, hours or days), or `nunca` / `never` when there is none (`AHFrame.lua`, `LastScanLabel`).
- **Start notice.** A press that starts a scan shows one info toast, `Full Scan iniciado: descargando subastas...` (en: `Full Scan
  started: downloading auctions...`, `start_started`).
- Bar states: `waiting` is indeterminate with the label `Descargando subastas del servidor...`. `processing` and `writing`
  fill to progress / total with the label of their phase only, `Procesando subastas` or `Guardando precios`. `paused` keeps
  its fill and its label names the state only, `En pausa (combate u operación)`. The bar never shows a number or a percentage.
- The bar's texts are the same whoever asked for the list. Only the button's tooltip says that another addon is scanning.
- While our own wait has no answer for 30 s (`slow`) the label of the waiting state reads `Sin respuesta del servidor, esperando`;
  the scan keeps waiting, and the wait still ends at 120 s.
- The bar shows no elapsed time.
- The bottom `Full Scan` button holds a fixed 136 px slot. Its label is always `Full Scan` (`button_idle`): the minutes of a
  wait are not in the label. It is **not clickable** while a scan runs in any phase, paused included, and during the cooldown
  after a scan. While a scan runs it stays fully readable and breathes (the pulse is the activity signal); only the cooldown
  greys it (45 % alpha). Its tooltip (`FullScanStatus.TooltipText`) says why it cannot scan and how long is left: `Ya hay un
  Full Scan en curso.` while a scan runs, `Solo se puede repetir un Full Scan cada N minutos.` with `Podrás escanear de nuevo
  en <time>.` during the cooldown, and otherwise `Lee todas las subastas de la casa abierta. Se puede repetir cada N minutos.`,
  `Deja la subasta abierta hasta que termine.` (en: `Keep the Auction House open until it ends.`) and the last scan line. While another
  addon's list is on its way (`otherAddon`) the button is greyed and the tooltip says `Otro addon está escaneando. Agio usará el
  resultado.` (en: `Another addon is scanning. Agio will use the result.`) with the time left. On an account with limits it says `El Full Scan no funciona con una cuenta de prueba.`
  (en: `Full Scan does not work on a trial account.`), also as the toast of a press. No percentage is shown anywhere in the Full Scan UI. While the window is shown and a cooldown
  runs, the button re-reads the status every second, so it re-enables at the end of the cooldown.
- A press refused by the scanner shows one toast: `start_busy` when a purchase or posting is in flight (`Espera a que termine
  la compra o publicación.`), `start_throttled` when the Auction House's client message system is throttled (`La subasta está
  ocupada. Inténtalo en un momento.`), and the other reasons with their
  own texts. The two texts are different on purpose.
- When a scan ends (`FULL_SCAN_FINISHED`) the window shows one toast through `Agio.Kit.Notify`, so the toast preferences
  of the configuration module apply (master switch and per-kind switches): `done` is `success`
  (`Full Scan terminado: N objetos actualizados en Xs`), `empty` is `info` (`... el servidor no devolvió subastas`),
  `timeout` is `warn` (`Full Scan sin respuesta en 120 s. Pulsa Continuar para leer por páginas.`, en: `Full Scan: no answer in 120 s. Press Continue to read by pages.`; without `Continuar` in the button: `Full Scan sin respuesta en 120 s. Inténtalo más tarde.`) and `failed` is `error`
  (`No se pudo iniciar el Full Scan`). `cancelled` is `warn` (`Full Scan cancelado. Quizá debas esperar %d min para otro.`, en: `Full
  Scan cancelled. You may have to wait %d min for another.`) and the button shows that wait. One button serves all states: `Full Scan` normally, `Continuar` (en: `Continue`) while the last Full Scan of the open house is unfinished (closed before completion, or a page reading that did not reach the end) and its turn is spent, or until 15 minutes after the request of a Full Scan with no answer in 120 s, and `Detener` (en: `Stop`) while reading by pages. `Continuar` never runs by itself: the click reads by pages. In every other case with a free turn the button is a normal `Full Scan`, which asks for the full list again; a page reading that runs at that moment goes on with `Detener`. Its tooltip explains in one line what is missing and what `Continuar` will do, followed by the remaining wait of the turn when Agio knows it. After no answer it does not say that the turn is spent, because Agio does not know it. The page reading ends with one toast: `Lectura por páginas terminada: %d objetos actualizados en %ds` when it read the last page, or `Lectura por páginas detenida. Se guardaron %d objetos (incompleta).` when the Auction House closed, the player stopped it or another search went out. Except after the player's own stop, the button offers `Continuar` again for as long as above and its tooltip says `La lectura por páginas no llegó al final. Continuar empezará desde la primera página.` (en: `The page scan did not reach the end. Continue will start from the first page.`). A refused press of `Continuar` shows the same toasts as a refused Full Scan. When the open house is unknown there is no `Continuar`. Only the `timeout` notice mentions `Continuar`, exactly when the button has it. A list that finished arriving before the window closed is complete and shows no `Continuar`. If the page scan gets no answer after bounded retries, it stops with `warn` (`Lectura por páginas detenida: el servidor no respondió. Se guardaron %d objetos (incompleta).`). All these texts are in the `fullscan` namespace, es and en.
- After a `done` scan, the Buy lists refresh without any list query: the session's live minimums are dropped, `Más vendidos`
  and Categorías re-render with the latest stored price and % Mkt, and the selected item's offers are searched once (the
  player's request). The hourly samples of the scan were already stored at that point.
- **One scan, one bar.** A list that another addon requested while our press waits is read as our scan: a late list, or an
  empty first one, keeps the same scan in `waiting`. The bar shows the whole scan once, from its first state to its end.
- **Full Scan logs.** The scanner writes its `fullscan.*` lines; the bar writes no log of its own. The ignored-list logs are
  written once per scan and reason, and the end logs carry `replicateEvents` (see `02-HISTORY365-MARKET-PROVIDER.md`, Full scan).

## Sell tab: posting the client holds for confirmation

- `PostCommodity` and `PostItem` return `needsConfirmation` when the client holds the posting until the player accepts its
  warning. Nothing is posted yet. `Agio.AH.Post.PostFromBag` then returns `false, Agio.AH.Post.NEEDS_CONFIRMATION`, keeps the
  posting as its single pending record (with the arguments of the call) and leaves the gate free: buying, searching and `R`
  work while it waits.
- The Sell tab opens **no modal**. The same `Publicar` button reads `Confirmar` (`sell_post_confirm`) and is enabled for that
  click only. Its click calls `Agio.AH.Post.ConfirmPending()`, which calls `ConfirmPostCommodity` or `ConfirmPostItem` with the
  same arguments, through the gate like any request. The button is disabled from that click on, so a second press cannot
  confirm the same posting. The pending record is cleared first, and the confirmed posting is recorded like any other and
  settles on `AUCTION_HOUSE_AUCTION_CREATED`.
- While a purchase is in flight or the client is throttled, the confirmation is refused for now (`warn ah.post post.confirm_refused`
  in the Post service; `info ah.sell post.confirm_busy` in the view): the posting keeps waiting, `Confirmar` stays enabled and
  the refusal toast is shown. If the confirmation call itself fails, nothing is posted: `warn ah.sell post.confirm_refused`
  (reason `confirm_failed`) and the posting ends.
- **Cancelling.** A posting waiting for its confirmation is dropped without posting when the Auction House closes
  (`AUCTION_HOUSE_CLOSED`), when the Sell tab or the window hides (`info ah.sell post.confirm.dropped`), when a second posting
  is sent (it replaces the pending one) and on `R`. The Post service logs `info ah.post post.cancelled` and emits
  `AH_POST_CANCELLED`, which settles the view's copy too. Nothing is recorded. Another request's timeout or failure does not
  drop it.
- `AUCTION_HOUSE_POST_WARNING` only logs (`info ah.post post.warning`). Agio hides Blizzard's
  `AUCTION_HOUSE_POST_WARNING` and `AUCTION_HOUSE_POST_ERROR` popups (`StaticPopup_Hide`, now and again on the next frame),
  because their Accept would not post.
- `AUCTION_HOUSE_POST_ERROR` means the client refused the posting. The held or in-flight posting is dropped and nothing is
  recorded (`PostLedger.DropHeldPost`), the gate is released, the Sell tab's pending state settles, and one toast
  `post_error` (kind `error`) is shown.
- The Api functions are `Api.PostCommodity`, `Api.PostItem` (both return `ok, needsConfirmation`),
  `Api.ConfirmPostCommodity`, `Api.ConfirmPostItem`, `Api.SupportsCopperValues` and `Api.GetAvailablePostCount` (see
  `docs/spec/01-CORE-API.md`, "Auction posting"). Each one is a single client call; only `Agio.AH.Post` calls them, and it does so
  inside `Agio.AH.Gate`.

## Sell tab: the Publicar button while a posting is in flight

- **Disabled with a reason, before posting.** With an item selected, `Publicar` is disabled when the price per unit is 0 (the
  header of its tooltip reads `Indica un precio por unidad.`), or when the typed quantity is not a whole number from 1 to the
  most one posting of that item carries (`Indica una cantidad entre 1 y N.`, N that maximum). The price is checked first. The
  reason is the first line of the advice tooltip of `Publicar`. The button repaints at once on every change of the price, the
  quantity or the selection: the typed boxes, `Máx`, a clicked offer, another item and a market price that arrives. The
  posting quote line (`N uds | cotización X`) is hidden while the quantity is not valid. Without an item selected `Publicar`
  behaves as before.
- **A held or armed posting is never disabled by these rules.** A typed quantity that stops being valid drops the posting the
  client holds, or disarms the NPC-pays-more warning, so `Confirmar` never sends a quantity the box does not show. A press that
  still reaches the handler with a price of 0 or an invalid quantity posts nothing and logs `warn ah.sell post.click_no_price` or
  `warn ah.sell post.click_qty_invalid`.
- **Disabled in flight.** From the moment the bridge accepts a posting until it settles, `Publicar` is disabled (greyed out),
  and its label is `Publicar`. A press that still reaches the handler posts nothing (`warn ah.sell post.click_refused`) and
  shows the busy refusal toast. A second posting cannot start while one is in flight.
- **Settling.** The posting in flight settles on the first of these, and only the first one counts:
  - `AUCTION_HOUSE_AUCTION_CREATED`: confirmed (`info ah.sell post.settled`, reason `confirmed`). It is the only outcome that
    records the posting and that may advance the selection (see "selection after a posting").
  - a posting error: `AH_POST_FAILED` (the client's `AUCTION_HOUSE_POST_ERROR`), or `AH_REQUEST_FAILED` with kind `post`
    (a game error that ended the posting's own request). Reason `post_error`. A client refusal shows the toast `post_error`
    (`Agio.Kit.ShowRefusal`, from the Post service). A game error of another request (a purchase, a search) does not settle it.
  - the safety timeout: 20 s after the call (`POST_SAFETY_TIMEOUT_SEC`) with no answer. Reason `safety_timeout`, logged at
    `warn`, with the toast `post_unconfirmed` (kind `error`): the posting may still have gone through.
  - `AH_POST_CANCELLED` (reason `cancelled`) or `AUCTION_HOUSE_CLOSED` (reason `closed`). Hiding the view does not settle a
    posting in flight; it only drops one that waits for its confirmation.
  - The generic busy timeout (`AH_BUSY_TIMEOUT`, 5 s, which also covers purchases) does **not** settle it: it logs
    `info ah.sell post.busy_timeout.ignored` and `Publicar` keeps waiting.
- **Back to enabled.** After a settled posting, `Publicar` waits until the client can take another request (the gate is
  ready and not busy), checking every 0.25 s (at most 32 checks; after that it comes back anyway, and a press then reports
  the refusal). The check only enables the button; it posts nothing.
- **Multi-part posts.** A stack posted in parts enables the next part only after `AUCTION_HOUSE_AUCTION_CREATED` of the part
  in flight. A part that is not confirmed keeps `Publicar` disabled.
- **Post ledger (`Agio.AH.PostLedger`).** A held posting is recorded only when its confirmation arrives. A held posting stays
  held past the gate's 5 s busy timeout (`info ah.post post.held_past_busy`): a late confirmation records it. A confirmation
  that arrives more than 20 s after the posting was held is not recorded (`warn ah.post post.unrecorded`, reason `stale`).
  The busy timeout drops a held cancellation only (`warn ah.post auction.cancel_unrecorded`). A game error (`UI_ERROR_MESSAGE`)
  drops what waits, logged and never recorded.
- **Prices in the Sell tab.** The bag list's price (the list and its sort) and the default price of the posting box when there
  are no live offers are the same value: `Agio.PriceEngine.GetPrice(key).lowest` when it is positive, else
  `Agio.PriceEngine.GetReference(key)`. Both are read through `Agio.PriceEngine` only. The bag list repaints on
  `FULL_SCAN_FINISHED`, on `FULL_SCAN_STATE` with state `idle`, and after the answer of an item search of the selected item.

## Sell tab: selection after a posting

- A confirmed posting (`AUCTION_HOUSE_AUCTION_CREATED`) that the Sell tab started, while the Sell tab is shown,
  sets the selection:
  - the posted item still has units in the bags: it is a stack posted in parts. It stays selected with its price and its
    competition as they are, the bag is read again, and `Cant` keeps the typed value clamped to what the next posting may
    carry (at most `min(bagQty, cap)`, the cap of `ClampPostQty`). Nothing is searched here: a search would take the client's message slot that the
    next `Publicar` needs, and its answer would reset the price;
  - the posted item's stacks are gone: the row now at the same position is selected (the last row when that
    position is past the end; `SellPlanner.NextSellIndex(list, postedKey, postedIndex)`), and the list scrolls so
    the selected row is visible;
  - an empty list selects nothing and the empty state is shown.
- A bag refresh that removes the selected item never highlights row 1 on the way: the selection goes straight to
  the row now at its position, by the rule above, and sends that row's auction search so its prices load (one
  search per new selection; the posting path does not send a second one).
- The selection after a posting runs the same path as a click on a bag row (`SelectBagItem`): default quantity,
  unit price, competition refresh and auction search.
- The advance applies only to a posting this view started. The pending record is set only when `Post.PostFromBag` accepts
  the posting. Only its confirmation (`AUCTION_HOUSE_AUCTION_CREATED`) moves the selection, and only when it arrives within 20 s
  of the posting (`POST_ADVANCE_WINDOW`) while the Sell tab is shown. A manual click on a bag row keeps the posting pending but
  stops it from moving the selection. A failed posting, a safety timeout or a hidden Sell tab leaves the selection unchanged.
  The settling rules and the button are in "the Publicar button while a posting is in flight".
- A confirmation without a live pending record refreshes the auction search of the selected item only while the
  Sell tab is shown.

## Sell tab: first listing of the selected item

- The Sell view is built when the Auction House opens, hidden. While it is hidden it sends no auction search.
- Nothing is selected until the Sell tab is first shown. That first show selects the first bag row (`auto`) and searches
  its auctions, exactly as a click on the row does, so its competition list loads without a click.
- Every show of the tab searches the selected item only when its listing is neither answered nor pending (a show after an
  answer keeps the listing; a request still in flight or parked is not sent again). A request that is lost while the tab
  is hidden (its answer or its parked request) is searched again on the next show.
- A selection made while the tab is hidden (the first row, the row at the position of a removed item, the selection after a
  posting) sends nothing; the next show searches it.
- A search the client refuses (throttled or busy) is parked in the gate's one slot and sent on readiness, also a search with
  several texts: its batch gives way to other waiting requests, never to itself. Leaving the tab
  drops the parked search (see "Navigation versus purchases"); the next show asks again.
- Every selection logs `sell.select` (`ah.sell`, info): `trigger` (`click` for a row click, `auto` otherwise), `cause`
  (`select`, `auto`, `bag`, `post` or `show`), `itemID`, `search` (`sent`, `parked`, `skipped` or `failed`) and `reason`
  (for a skip: `hidden`, `listed`, `pending` or `no_item_key`; for a failure, the refusal).

## List price refresh (the refresh icon next to the Buy search box)

- An icon-only control right of the Buy search box (`refresh` in `UI/Theme/Icons.lua`: the prototype's `Media/Icons/refresh.png`) refreshes the prices of the list on screen: the first 50 rows in Categorías, Más
  vendidos and the materials search (`PriceRefresh.CAP`). It asks in batches: one `Query.SearchItemKeys(keys)`
  (`C_AuctionHouse.SearchForItemKeys`, up to 50 keys) per batch through the gate's `refresh` kind; the browse answer
  gives each item's minimum price; a late answer of an earlier batch is ignored and never reaches Categorías. An empty answer
  is never a batch's answer: the batch times out and is skipped.
- `Agio_AH/Modules/PriceRefresh.lua`: one `Query.SearchItem(itemKey, "refresh")` at a time, the next after the answer,
  through the gate as its own kind: a purchase in flight holds it, a waiting player request goes first, a throttled step
  retries every 0.25 s and on `AH_THROTTLE_READY`, a step with no answer in 6 s is skipped and its late answer ignored.
  Answers are matched by item key; each one updates that row's price and %MKT at once through `ListPrices.Remember`. The price of the
  answer is stored by the central recorder of the query adapter (see "Search answers" in `02-HISTORY365-MARKET-PROVIDER.md`), once per answer, whichever window asked. The keys that the answer prices (a minimum buyout above 0) are applied. An item of the batch that a
  **complete** answer (`Api.HasFullBrowseResults`) does not hold has no offers in the open house: its absence is recorded
  (`Query.RecordBrowseAbsent`) and its row shows no price. An answer that is not complete, a batch with no answer and an item
  that is listed without a buyout prove nothing: the item keeps the price it had. An item of a buy list stays in its
  list with no price: only the player removes it. `ListPrices.Remember` writes a
  copper value of 0 (an opened item with no offers shows 0) and writes nothing for a nil or non-numeric value. The same answer
  seen by a second listener in the same frame (same frame time, same item keys) is taken once and not priced again. The Sell view and the Sniper ignore answers for keys they did not ask for (`Query.SameItemKey`).
- Progress shows in the footer bar ("Actualizando precios n/N", a filling bar; a running Full Scan keeps the bar). The icon
  is dimmed while it runs; a second click stops it. It stops on a mode change, a tab change, the view hiding, the AH
  closing, a Full Scan or Sniper start; it is refused with a toast while a Full Scan, the Sniper, or another list's
  refresh runs, or when the list is empty. Logs: `refresh.start`, `refresh.step`, `refresh.step.timeout`, `refresh.late`, `refresh.stop`, `refresh.done`.
- **Sell bags list refresh (the refresh icon in the Sell bags header).** The Sell tab has the same icon-only `refresh`
  button at the right of the bags header, directly left of the hidden-items icon (hidden while the ignored list is shown).
  It runs through `PriceRefresh` with owner `"sell"` and refreshes every sellable item in the bag list (no soulbound or
  unsellable items, each item once) through the query gate as kind `"refresh"`. Only one refresh runs at a time across
  Buy (`"buy"`), the quick buy lists (`"quick"`), Arbitrage (`"deals"`) and Sell (`"sell"`). Progress shows in the footer
  loading bar (`Actualizando precios %d/%d`), the icon is dimmed while running, a second click stops it, and it stops when
  leaving the tab, hiding the view, closing the Auction House, or when a Full Scan or the Sniper starts. When prices arrive,
  the bag rows, reference, net line and selected item's advice update without overwriting a typed price, moving selection or
  scroll, or posting anything.
- The materials search sequence also stops when the view hides or the tab changes.

## Browse mode: Ver subasta

The browse mode shows the Auction House window with no auction house open, to look at the prices Agio knows. It is opened from
the minimap menu entry **Ver subasta** (en: "Browse Auction House") (`Agio_AH/UI/AHFrame.lua`, `AHFrame.OpenBrowse`; see
`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, "Minimap button and menu"). The entry carries the **SYNC** tag, which says that the
browse has more prices with Agio Sync; it opens without Agio Sync too. It sends no query to the client and offers no action on the
auction house.

- **Opening.** With an auction house open the request is refused with an info toast ("La casa de subastas ya está abierta.").
  On success the window opens in browse mode, the buy lists window opens beside it (see "Buy lists window"), and the item index
  is built once for the session (`Agio_AH/Modules/BrowseIndex.lua`). Logs: `browse.open` (info, with the counts of the index),
  `browse.refused` (info), `browse.close` (info, with the length of the session).
- **Auction house.** The native icon, the **Full Scan** button, the price refresh icon and the `Actualizar ofertas` button are hidden. Of the window tabs
  (Buy, Sell, Sniper, My auctions) only the Buy tab stays, labelled **Precios** (en: "Prices"). No offer is read or drawn, and the
  offers column is not shown.
- **Layout.** The list keeps a narrow left column of 262 px by default (`AHFrame.lua`, `BROWSE_LIST_W = 262`, the prototype's
  `.ah-left` width). The player resizes it with the divider; the ratio is saved as `browseCol1Ratio` and kept between 0.15 and
  0.45 of the window (`AHFrame.lua` lines 235-237). The price panel takes the rest of the window. Under its chart, the block of rows and the three house prices stand side by
  side when both fit (the block on the left), and one under the other in a narrow panel (`SideChartPanel:SetBrowseLayout`).
- **Source line.** The title band shows where the prices come from and how old they are: with Agio Sync present, "Precios de Agio
  Sync · <age>" (the age of the newest Agio Sync price, in minutes, hours or days, or "sin fecha"), then "Tu último escaneo: <age>" (or "nunca"), the
  age of the player's last Full Scan. Without Agio Sync only the scan part shows. The line is hidden when it does not fit between
  the title and the close button.
- **Left: the lists.** The Buy list has two modes in browse, the same as the Buy tab's navigation: **Categorías** (shown only
  when the known named items form categories; built by `BrowseIndex.BuildCategories`, with the category filters of the Buy tab)
  and **Más vendidos** (the top sellers ranking of `Agio.PriceEngine.GetTopSellers`, the same rules as the Buy tab, shown only
  with sales data; see "Buy tab: `Más vendidos`"). The mode switch is at the top and the search box sits under it, on the Categorías
  tab only (no refresh icon); on Más vendidos the box is hidden and the list takes its room. With one tab only, the switch is hidden
  and the box is at the top.
- **Text search (#158).** The box searches the browse index, not the picked category: every known item whose name holds the text
  (by part of the name, folded as the names are; several names separated by `;` or `,`, as Buy's search does), in
  slices of 400 index entries per frame so the list does not stall, debounced while typing. It sends no query to the client. The
  results use the list's sort and price columns and take the same clicks as a category row. An empty box (or its clear button)
  brings back the category or Más vendidos that was shown; a text nothing matches shows "No item matches the search." (es:
  "Ningún objeto coincide con la búsqueda."). The names the index gains while a search is shown join its results. The text stays
  when the tab changes to Más vendidos and back; it is dropped when the window closes and when Buy and browse switch.
- **Known items only.** The index holds the items Agio already knows (`PriceEngine.GetKnownItemKeys`: the keys of the price
  provider and the latest prices of the realm). It stores no price; every price is read through `Agio.PriceEngine` when a row is drawn. A row
  needs the item's name: the stored name, the name shipped with Agio or the client's cache. A name the client has not cached is
  requested, and the row appears when the answer arrives. An item with no name is not listed, and no "Item #id" row is shown.
  Categories list named items only.
  Every named item is listed and counted, with or without a price, in every category, in the text search and in Más vendidos (owner
  decision of 0.18.3, which replaces #166): a row with no price shows an empty price cell, and its price appears when one
  arrives. Browse mode has no limit of rows per category or per search: the list
  loads in parts as the player scrolls, in every order of the menu (the whole list is ordered first, then only the rows needed are built),
  and every known item is listed too: an item with no quote says so in the offers grid when it is opened.
  The items a scan or a price answer adds join the index with the browse window open or shut (in slices of frames, one pass for a
  burst of events, at most 5 s after the first); the Buy tab's header count and, in browse mode, its category counts are drawn again when they change
  (#154). In browse mode, the list of a category is read when it is picked; the items the index gains while it is shown join the list, each
  in its place in the current order (no query; the rows, the selection and the scroll stay). With the Auction House open, the category tree shows no count beside each category (the count only covers known items, not items for sale), and a category waits for the game's answer instead of listing known items first (see "Buy tab: item list header line"). A category with no row once its answer is in shows
  "Nothing in this category is for sale" (es: "No hay objetos de esta categoría en subasta"), and the loading state while it waits.
  A price update with no new item starts no join.
- **No Full Scan yet.** While the player's house has no Full Scan and no market data, every empty list says "Haz al menos un Full
  Scan en la casa de subastas para ver aquí sus objetos." (en: "Run at least one Full Scan at the auction house to see its items
  here."). With the house open, `Más vendidos` says "Haz un Full Scan para empezar." in the same case.
- **Right: the side panel.** The side panel (`SideChartPanel`, see "Side panel") shows the price chart of the
  selected item and its last known price.
- **Buy lists window.** It opens with the browse window, docked beside it as in the Auction House, open or minimised as the
  player left it. It has no close button here either: it is minimised, never closed on its own. Its lists stay
  editable as in the normal mode. Its price refresh button stays visible; a press is refused in browse mode (no query is sent) with
  the toast "Sin casa de subastas abierta no se actualizan precios." (en: "No auction house is open, so the prices are not
  refreshed."). Its rows need names the same way as the browse list.
- **Closing.** Closing the browse window ends the session and closes the buy lists window with it. The next opening, or an auction
  house opened by the player, starts from the normal controls: an auction house that opens while the window browses switches it to
  the normal mode (`browse.mode`, info).

## Buy lists window (Listas de compra)

### The lists belong to the player (locked by the owner, 2026-12-24)

- Only the player, through Agio's own windows, creates, changes, reorders or deletes a buy list. Agio offers no function that
  lets another addon do it.
- The compatibility with Auctionator (`Agio.AuctionatorBridge`, published only while Auctionator is not loaded) gives other
  addons prices, ages, the full scan and searches. It has no `CreateShoppingList` and no `DeleteShoppingList`, and
  `MultiSearch` only searches: it never writes a list.

- A `Theme.Window.Create` window (`AgioQuickBuyListFrame`, layout key `quickList`). It is **always docked** to
  the left or right edge of the Auction House window (4 px gap), follows its height and moves and closes with it; there is no
  undock, free move or free height. The width is 340 px by default (300 to 460 px). Its layout (`windowLayout.quickList`)
  stores `dockSide`, `w`, `minimized` and the active list's stable `id` (Favorites is `"favorites"`, never its translated label).
  While the Auction House is closed it sits at the top right of the screen.
- **Always there (owner decision).** It opens by itself with the Auction House window and with browse mode, on every tab, and goes
  away only when that window closes. Nothing else opens or closes it: it has no close button, Escape does not close it on its
  own, and the Buy tab has no Listas icon.
- **Stacking.** The lists window and the Auction House rise together: a click, a drag start or a drag end of either one raises
  the other too, so no other Agio window is left between them. Another Agio window clicked later (such as Deals) goes over
  both. While the lists window is not shown it behaves as any window.
- **Minimise, as on the website.** The title bar has a minimise button: a chevron that points **to** the Auction House
  (docked right: `chevron_left`; docked left: `chevron_right`; tooltip "Minimizar listas" / "Minimize lists"). Minimised, the window is a 44 px strip on the same side with the height of the
  Auction House. The strip shows a chevron that points **away** from the Auction House (docked right: `chevron_right`; docked left: `chevron_left`), at its top, and the number of items of the active list,
  at its bottom. It shows no word (no "Listas" / "Lists", in either language): the strip is only the chevron and the count, and
  it adds no other text in their place. A click anywhere on the strip opens the window again (tooltip "Mostrar listas" /
  "Show lists"). The first time it is open; after that the state is remembered (`minimized`).
- **Roll animation.** Minimising and opening roll the window sideways, from or towards the Auction House, in 0.2 s with a smooth
  end. The edge next to the Auction House does not move. The window itself is never clipped (the client keeps a clip area after a
  roll and cut the window after a move, #141): the content is hidden while it rolls and drawn again when the roll ends, and it is
  not laid out again on each frame. A click during the roll turns it back from where it is. When the Auction House opens, the window appears in its
  remembered state with no animation.
- **Change side by dragging.** There are no side arrows. The player drags the window by its title bar, or by the strip when it is
  minimised. While it is dragged, the place where it would dock (left or right of the Auction House, with the size the window has
  now) is highlighted in the accent colour; the side is the one of the half of the Auction House the cursor is on. On release the
  window docks to the highlighted side, and that side is remembered. When it does not fit there, the Auction House moves
  sideways just enough to make room; when both are wider than the screen, a toast says so and it stays where it was. A press with no drag does not move it. A drag that is
  interrupted (the Auction House closes) keeps the side it had.
- **Following the Auction House.** When the Auction House has no saved position (`windowLayout.ah` / `windowLayout.ahView`), the pair (Auction House and buy lists window) opens centred as one unit when it fits on screen; when the pair is wider than the screen, the lists window docks on the side with more room. A saved position is not changed when opening. While the Auction House is dragged by its title bar, the buy lists window is unclamped so it follows without overlapping the house. When dropped, the lists are clamped and placed again whole and on screen: on the opposite side if the preferred side has no room, or moving the house only as much as needed if neither fits (saving the house's final position). The player's preferred side is not changed. A live press or drag on the visible strip and a valid open-window width during a resize are preserved when placement runs.
- **Title bar.** The active list's name at the left (with the star icon for Favorites), the minimise button and one
  `Listas` menu. The menu is the only place for list actions: each list with its count (Favorites first, marked with its
  star), `Nueva lista`, and for the active list `Renombrar`, `Nuevo grupo`, `Editar como texto` (`exportar · importar`) and
  `Borrar la lista` (last and `Renombrar` never for Favorites), then `Deshacer: <last edit>` when the session undo stack is
  non-empty. There is no footer icon row, no Options button and no inline name form: names are asked in a small dialog (Enter
  confirms, duplicates and the fixed name are refused). Deleting a list asks for confirmation; deleting a group is immediate and
  keeps its items in the list root; Undo is one click with no confirmation.
- **Listas de compra data.** Lists live in `Agio.db.shoppingLists` (state): each list has a stable `id`, a `name`, `items`
  and one level of `groups`; unresolved texts live in a group flagged `unresolved` ("Sin resolver" / "Unresolved"). Favorites is
  a normal stored list with id `"favorites"`, always first, its translated label from i18n (`Favoritos` / `Favorites`), no saved
  name, never renamed or deleted, and the name is refused in both languages by `CreateList`, `CreateGroup`, `RenameNode` and the
  transfer edit. Groups hold one level (`too_deep` otherwise). `DeleteNode` of a group moves its items to the list root for
  every list; `MoveItem` moves records between root and groups of any list, Favorites included.
- **Names that follow the language (issue #102).** Only the lists Agio delivers carry a name in both languages: the prebuilt
  lists of the addon (`preset:raid_consumes`, `preset:dungeon_healer` and the other dungeon lists, see
  `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, step 7) and a ready-made list copied from agioah.com, with its groups. Such a list or
  group holds `names = { es, en }` beside its plain `name`. The text it shows is `BuyLists.LabelOf(node)`: the `names` entry of
  the language Agio shows (`Agio.Strings.Lang()`, Agio's own setting, the client's language when it is on automatic) when it
  holds one, else `name`. A language change shows the new name at once, with the lists window open too. The prebuilt list
  takes both names when Agio creates it; a list stored before keeps its plain name (no migration). A list or group the player
  creates or renames has no `names`, so its name is never translated: a player's "Pociones" or "Consumibles de raid" stays as
  written. Favorites and the unresolved group keep their own translated labels.
- **Deleted ready-made lists (#260).** Agio remembers which prebuilt lists the player deleted, and which items the player removed
  from one (`Agio.db.shoppingListPresets`), so neither a reload nor an update brings them back. Only the player does: with the
  Welcome (a list the player does not have comes back complete; finishing it again never brings back an item removed from a
  list that is there), or with **Load selected** in Configuration > Auction House > Ready-made lists, which also puts a prebuilt list that is
  there back to its original items (`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, "Auction House page"). An item leaves a prebuilt list as removed by any way:
  removing it, moving it to another list (dragging it there too), or saving a text that no longer has it. Moving it back, adding it
  by hand or writing it again in the text clears that record; a move inside the same list, or deleting one of its groups, removes
  nothing. **Undo** brings back the item and the record as they were. A prebuilt list created while another list
  holds its name takes a suffix, as the next rule says.
- **One label per name, in both languages.** A list (or a group of one list) never shows the same label as a sibling in either
  language. A name a sibling holds, in its plain name or in either `names` entry, is taken, for a create, a rename, an import
  and a text edit alike; the fixed Favorites name and the unresolved name are reserved in both languages. A repeated name takes
  one suffix (` 2`, or ` (2)` for an imported list) that is the same in every form of the name.
- **Search and suggestions.** One search box ("Buscar o añadir (separa con ;)", shared tooltip from Theme) uses the shared
  `Agio.ItemMatch` wide matcher (`;` and `,` separate terms, case and accents folded; `lingote` also finds `Barra`, see 01-CORE-API). It
  filters the active list. Above the list, the box "Añadir a <lista>" offers the sellable catalogue items (`Agio.ItemCatalog.SearchSellable`:
  the stored names and the browse index's names not stored yet) that are not in the active list root or groups, each with +,
  icon, name and price. Items with a market price come first, then names that start with the text, then words that start with
  it, then the name. Every item that shares a name is offered. Only items the Auction House takes are
  offered: no bound, quest or account item, no item whose binding is not known yet and no internal item of the game. The box shows 5 rows at a time out of at most 200 hits; when there
  are more than 5, its header shows the position and the true total at the right ("1–5 / 51"). The mouse wheel over the box
  moves it one row per notch, clamped at the ends; the list under it does not scroll, and a wheel turn only draws the rows (no
  new search). A new text or another active list starts at the first row. A click adds its row; Enter adds the first row
  shown. A search made before the browse index is built waits for it, and the open search is drawn again when it is ready
  (keeping the window). The refresh icon sits beside the search box.
- **Drag and drop.** An item can be dragged to a list root or to a group of the active list (`Agio.UI.ItemDrag`: a ghost follows
  the cursor, and the target under it lights up when it accepts). An item dragged from the Auction House (an offer row or the
  item of the Buy list, a Sniper group line) is added to the target. An item dragged from the active list moves to the target.
  An item already in the active list is moved from its place to the target, and a drop on the place it already holds does
  nothing.
- **Limits.** A name of a list or a group is at most 30 characters (a longer name is cut; a suffix such as ` 2` fits in the
  same 30). The suggestions under the search box show 5 rows at a time, out of at most 200 hits. An import from the text (`Editar como texto`) is
  refused as a whole (`too_many`) when the text holds more than 100 lists or more than 10,000 items.
- **Count and order bar.** "N objetos" (root, groups and unresolved texts) and the order picker Manual, Nombre, Precio,
  `% del mercado` (default Manual, which keeps the stored order, no column headers). The chosen order is saved in the
  window layout (`windowLayout.quickList.order`) as the last used one and restored when the window opens again, after closing
  the Auction House or reloading the client; an unknown stored value reads as Manual. Items without the chosen value go last;
  ties keep stored order. Each block (root, each group, unresolved) sorts on its own.
- **Rows.** Item icon, quality-coloured name, compact price and coloured % of market; an unresolved text shows the `?` icon,
  italic text and `—` as price. The hover `⋯` menu (`Más acciones`) offers `Buscar en la subasta`, `Avisar a este precio...`
  (icon `bell`), `Mover a <grupo>` / `Sin grupo` (when the active list has groups and the item is in a group) and
  `Quitar de la lista`; the unresolved row only offers `Quitar de la lista`. Removing takes an item out of the active list root
  and groups; a row click shows the item in the Buy tab (`AHFrame.ShowBuyItem`, same selection as the Buy list) and the row
  highlight follows the Buy tab selection (`AH_BUY_SELECTION_CHANGED`, `AHFrame.GetBuyItemId`). Hovering an item row shows the
  game item tooltip.
- **Price alerts (#222).** From an item's `⋯` menu, `Avisar a este precio...` / `Tell me at this price...` opens a dialog where
  the player enters, changes or removes a target unit price (in gold, silver and copper, e.g. `10g 50s`; empty or the remove
  button clears it). A text that is not a price is refused and the dialog says why, keeping what was typed. A thousands
  separator is refused (`1.500g` or `1,500g`: a point or comma followed by exactly three digits is never read as decimals).
  The target is saved on the item record as `alertCopper` by `BuyLists`; old saved lists without it keep loading normally, and
  `PrebuiltLists.WouldLoseChanges` / `Reset` treat it as player data so a reset that would remove it asks first. Setting,
  changing and removing an alert each keep an undo step. **Edit as text** keeps the alert of every item that stays in the list.
  Exported lists, and lists imported as new, carry no alerts.
  The rule lives in the pure module `Agio_AH/Modules/BuyAlerts.lua`. When a search, a refresh or a Full Scan reads the item
  live in the open house at or below `alertCopper` per unit, Agio shows an in-game toast only (never the bell) with the item
  name, the price found and the player's target; many items found in one scan produce one toast with the count instead of a row
  of toasts. Each alert fires once per drop and arms again only after the item has been read above its target (a reading of the
  player's own auction above the target counts too). The fired state
  belongs to the house where the item was read and survives closing the house, until the client is reloaded. Saved, imported or
  synced prices never trigger an alert, nor does the total price of a stack. Alerts never buy and never send a search. Their one
  request: when the house opens and the player has at least one alert, Agio asks once for the player's own auctions through the
  shared query service, behind anything the player does; it never asks again for this in that visit, and asks nothing when there
  is no alert. Refused or unanswered, there is no toast and no retry loop: the own auctions stay as the client knows them. When no alert is set, a scan pays no extra work; with alerts set, each row does one lookup by item id,
  and only the rows of an item with an alert read more (their link, and their owner).
- **Price alerts: another variant.** A reading never fires for another variant of the item: a random suffix, or an item level
  other than the base level of the item. While the base level is not known, Agio asks the client for it and does not judge that
  reading; the next one is judged. In a Full Scan the variant is read from the auction link, and a row of an alerted item with
  no readable link is not judged.
- **Price alerts: the player's own auctions** never fire.
  - A search skips them. A refresh or a browse that says the player has an auction of the item fires only when the price it
    shows is lower than the player's own lowest unit price for that variant, as the list of own auctions of the client holds it
    (and the auctions posted through Agio in this session, until the client's list is read
    again or the auction is cancelled). While that list holds no auction of the item, nothing fires from
    that row. Limit: an auction posted outside Agio after the list was last read is not known, and may fire.
  - A Full Scan skips the rows whose owner is one of the player's characters. A row with no owner name does not fire when the
    player is known to have an auction of that item (the own auctions captured for the inventory, the client's list, or an
    auction posted through Agio in this session). Limit: an auction Agio has never seen is not known.
- **Groups.** A chevron header with the name in small caps and its count; a click collapses/opens it. Hover `⋯` offers
  `Renombrar` and `Borrar el grupo` (items stay in the list root). An open empty group shows `Vacío. Arrastra objetos aquí o usa «Mover a» en su
menú.` It wraps to a second line at the narrowest window and is never cut. The unresolved group is always last, stays open, has no group actions and uses warning styling.
- **Editar como texto.** One dialog opens the active list's `agio-lists` JSON with one line that explains export and import. The
  text is a multi-line area that fills the dialog between that line and the buttons (owner, 2026-12-24). Its buttons:
  `Copiar` (selects the text, focuses it and toasts "Pulsa Ctrl+C para copiar.", D12), `Importar como nueva` and
  `Cancelar` / `Guardar`. Import as new adds every list with a free name: a repeated name takes `" (2)"`, `" (3)"`… and
  existing lists are untouched; Favorites exports with its translated label and an edit ignores the text's name. An imported
  list or group may carry `"names":{"es":"...","en":"..."}` beside its `name`: a pair is kept only when both texts are
  non-empty after the 30-character cleaning and neither is a reserved name, and anything else is ignored without an error. An
  imported list whose name, or a names entry, is taken takes the same suffix in every form. Export never writes `names`: it
  writes the label shown now. A save keeps the stored `names` of a list or group when the text's name equals the label that
  was shown when the dialog opened, and clears them when the name changed (the plain name becomes the text's name). The stale
  guard covers the label too, so a change of language while the dialog is open refuses the save as stale. Save parses
  the text, checks it (exactly one list, no duplicate or reserved name for a normal list), shows a summary confirmation
  (+added, -removed, unresolved) and applies it only if the list content is still the one the dialog opened with (stale-content
  guard). JSON format `agio-lists` v1: `{"format":"agio-lists","version":1,"lists":[{"name","items":[{"id"|"name"}],
"groups":[{"name","items":[...]}]}]}` through `Agio.Json` and `BuyListsTransfer`; unresolved texts are kept and reported. An
  item of a list holds only its item id (or its text, when it matches no item): a list has no wanted units and no maximum
  price per item. An imported text that still carries `want` or `maxPrice` imports its items and ignores those two fields. Edits, imports and Undo keep the whole store in the session undo stack (`BuyListsTransfer`, up to 30 steps,
  never saved) with the label of the last edit. A confirmed load of ready-made lists from Settings > Auction House that resets a list clears the session undo stack, so no earlier undo can bring that list back; a load that only imports missing lists keeps the undo stack, and undoing an earlier edit never removes or changes the imported lists. The lists the Welcome imports follow the same rule (`Agio.PrebuiltLists.ApplySelection`); a list the player already had does not count as imported. When an undo brings back another list with the label of an imported one, the player's list keeps its name and the ready-made one takes a free name (the suffix of the one-label rule). One step is different: **Undo** of a list's deletion brings the list back as it was when it was deleted, with the player's items, groups and removed items, also when the same list was loaded again since; the loaded copy, which can be loaded at any time, is replaced. Steps are taken in order, so later edits of the loaded copy are undone first. Steps older than the deletion do not change the list it brought back.
- **Status bar.** At the bottom of the window: `Precios del último escaneo` before any completed refresh,
  `Actualizando precios: x de y` while the price refresh runs (it covers every list and subgroup, active list prices first,
  through `PriceRefresh` with owner `quick`), `Precios actualizados ahora` within the first minute and `Precios de hace N min`
  after. Refresh with an empty active list is refused with a toast; in browse mode it is refused with the browse toast (no
  query). `PriceRefresh.Dispatch` hands browse answers to the running refresh. Clicking a row loads the item in the Buy tab
  and leaves the window open; the window never buys.

## Item list price (Buy tab lists: Favoritos, Categorías, Más vendidos, search)

- **Live search prices across the lists.** Selecting an item in the Sell tab (a bag row whose competition search answers)
  updates that item's price in the left bag list and in the buy lists (Listas de compra, Favorites included); selecting an
  item in the Buy tab updates its row in the Buy item list, the buy lists with the same price. The value is the cheapest
  live unit offer of the answer (`ListPrices.CheapestUnit`). Sell keeps it per item for the left list (`SellView`
  `livePrices`) and emits `AH_LIVE_PRICE`; Buy keeps it in `liveMins` and emits the same event; `QuickBuyList.ApplyLivePrice`
  updates the stored lists' price map and redraws, and the other list view updates its rows on `AH_LIVE_PRICE`.

- The right-aligned price of every row of the left item list is `Agio.Money.FormatCompact(minPrice)`
  (`BuyView.lua`, `RenderItems`); `—` when there is no price. `Money.Format` is unchanged and keeps its other uses.
- `Money.FormatCompact(copper)` is pure and uses the coin colours of `Money.Format`:
  - gold present (`g > 0`): gold and silver, silver always two digits, **copper omitted**: `1g 25s`,
    `120g 05s`, `150g 00s`;
  - no gold, silver present (`s > 0`): silver and copper, copper always two digits: `12s 45c`, `2s 05c`;
  - neither: copper only: `56c`, and `0c` for zero;
  - a negative value gets a leading `-` (`-56c`, `-1g 25s`); `nil` or a non-number is `0c`.

## Side panel (`SideChartPanel`)

The docked side panel of Buy, Sell and the Sniper shows, in this order and nothing else: the item (icon and name), the
period picker, the price chart, the chart's marks, the block of rows and the three house prices. The panel is the same
whichever house is open. It scrolls when it is taller than the window.

### Chart marks

- One line under the chart with one mark per series, no text: minimum, market and historical, each in the colour of its
  line. The whole height of an entry is clickable and it takes a hover tint.
- A click hides or shows the series; the mark of a hidden series stays dimmed.
- The tooltip of a mark (`Theme.Tooltip.ShowLines`) has the name of the series, one short line that says what it is and,
  muted, that a click hides or shows the line.

### Block of rows

A row without data is not shown; with no row the block is not drawn. When a label and its value do not fit side by side
(a narrow panel, a large text), the value goes on a second line. The chart's marks show only while the chart has history
to draw. A house price is never cut: when the three cards cannot show every price whole, the houses are three compact rows in
one block (dot, name, price at the right; the age on every row that has one when all of them fit, else on none and each in its row's tooltip). The period picker goes
under its label when both do not fit.

| Row | Value |
|---|---|
| `Mínimo actual` / `Current minimum` | only in `Ver subasta`, which has no offers table: the house's lowest price |
| `Precio normal` / `Normal price` | the 14-day median (`typical` of `PriceEngine.GetHouseStats`) |
| `Ventas/día` / `Sales/day` | the market's units a day and, muted, the player's own: `198 · tú 4,2`. With only one of the two, that one |
| `Equilibrio` / `Break-even` | `Money.BreakEven` of the own house's reference price at the shown house's cut |
| `Más barato` / `Cheapest` | the cheapest weekday and 6-hour window to buy: `martes, 06–12 h`. With only one of the two, that one |

- The shown house is the neutral one while it is open, else the open house, or the own house while the Auction House is
  closed. The market's units a day are the house's `salesPerDay`; for the own house without that figure,
  `PriceEngine.GetDemand`. The player's own are `PriceEngine.GetOwnSalesPerDay` (from 3 sales in 14 days).
- The tooltip of `Más barato` gives each percentage against the average and the most expensive weekday as the best day to
  sell (`PriceEngine.GetBestTime`).

### Price by house

- Three compact house boxes in one row, in this order: Horde, Alliance and Blackwater, the neutral house (`house_horde`,
  `house_alliance`, `house_neutral`), with no section title. Each small box has a round dot and its label, the value
  (`Agio.Money.FormatCompact`, or `--` when there is no real price) and an age line.
- **Values.** The player's own house shows its reference price (`PriceEngine.GetHousePrices`); the other houses show the
  most recent of their last known price and of the houses file (see `docs/spec/02`, "Auction House prices by house"). Nothing is estimated.
- **Current house.** While the Auction House is closed, the own house is the current one. Its age reads `now` only while the
  price is live: the own house's reference price, or a scan read less than one hour ago (`LIVE_AGE_SEC = 3600`). Any other
  cell shows its age: minutes under an hour, hours under a day, else days, from the exact `ageSec`. The other faction and
  the neutral house take that exact age from the houses file's `asOfHour` (the hourly Blizzard export); only a row without
  the hour column falls back to whole days.
- **Neutral house.** There is no price history of the neutral house, so while it is open (`SideChart.IsNeutralMode()`) the
  panel has no period picker, chart, marks, `Más barato` row or `Pedir historial`: the item, the rows of the neutral house
  and the three house prices.
- Opening or closing the Auction House re-reads the mode and the panel at once (`AUCTION_HOUSE_SHOW` and `AUCTION_HOUSE_CLOSED`).

## Sniper rules

- **Result headers.** Hovering a header of the result table (`OBJETO / SUBASTA`, `% MKT`, `PRECIO`, `GANANCIA`) shows its full name
  (`Objeto`, `% del mercado`, `Precio`, `Ganancia`) and what it means, as `<name>: <meaning>`. The profit is what is left when reselling at the market price after the auction house cut.
- **Aside: Resumen and Mejor deal.** The aside of the Sniper window (`SniperView.lua`, `CreateAside`) has two blocks. **Resumen**
  (`Summary`) lists four rows: `Deals` (`Deals`, the number of lots captured), `Objetos` (`Items`, the number of item groups),
  `Lotes revisados` (`Lots checked`, `%d de %d`: the lots checked of the queued ones) and `Ganancia potencial` (`Potential profit`,
  the sum of the positive estimated profit of every lot). **Mejor deal** (`Best deal`) shows the first lot of the first group, the
  groups being sorted by their % of the market: its item, `Precio` (`Price`), `% del mercado` (`% of market`) and `Ganancia`
  (`Profit`). With no lot it shows the empty text `Aquí verás el mejor deal: el lote más barato frente a su precio de mercado`,
  its icon and text centred in the block below the caption. The results table empty message is centred in the results area below its headers.
- **Sniper reference price (owner decision, 2026-12-25).** The Sniper and BiS compare every lot with one reference of the open
  house, read through `Agio.PriceEngine` only: the market value (`GetMarketValue`, `typical`) when there is one, else the usual
  price (`GetUsualPrice`, see `02-HISTORY365-MARKET-PROVIDER.md`). The latest lowest is never the reference: the Sniper's own
  browses write it, so every price would compare with itself and no lot would pass. The reference is captured with each lot and
  is the one used by the lots test, `SniperEngine.CheckBuy` (before buying), `% del mercado` and the profit. Other windows keep
  their own reference.
- **Sniper texts (owner decision, 2026-12-25).** They show only when Agio Sync is not present (`Agio.Sync.IsPresent()`) and the open house has no market data (`PriceEngine.HasMarketData`:
  no Agio Sync prices and no desktop-app prices for that house); with Agio Sync or desktop-app prices active neither text shows and nothing changes.
  By the number of complete Full Scan days of the open house (`PriceEngine.GetScanDays`):
  - 0 days: the empty text of the lots list says `Haz un Full Scan para empezar. El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.` (en: `Run a Full Scan to get started. The Sniper needs several days of scans; you can also download the history from Agio's website.`) instead of
    the start text. The Sniper still starts; with no reference it finds no lot.
  - 1 or 2 days: the empty text of the lots list says `El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.` (en: `The Sniper needs several days of scans; you can also download the history from Agio's website.`), and a muted line `Los datos son imprecisos sin varios días de historial.` (en: `The data is imprecise without several days of history.`) sits between the results header and the lots. It stays visible also when there are lots, the lots list moves below
    it, and it is measured so it never overlaps at the maximum text size. The Sniper works normally.
  - 3 or more days: no text.
  After a Full Scan ends the window updates by itself (`FULL_SCAN_FINISHED`). The usual prices are in the load-on-demand
  addon `Agio_History`: the Sniper loads it when it starts and before it reads the notice (`HistoryStore.Ensure`).
- The Sniper is independent of the Buy tab: no `Cantidad`, no multi-row highlight (guarded by a source test). Its lots only follow the saved mode for the confirmation: under Ask Mode each lot asks in the `Confirmar compra` modal; under Quick a single-auction lot is bought directly, unless it is over the safe-buy ceiling, and a commodity lot waits for the second click on `Confirmar` (see "Mode hierarchy").
- The results grid ends with the Comprar button as its last scrolling column (at least 64 px and sized to its label, 6 px from the right edge while the columns fit), as in the Buy offer grid. Its header slot is empty.
- Each group line carries a **Ver** button, the same size as Comprar (`OfferGrid.BuyLabels`, at least 64 x 18). It loads that item in the Buy tab through `Agio.UI.AHFrame.ShowBuyItem`, where every auction and quantity is readable; it never buys.
- Every row is one atomic lot captured by `SniperEngine`. Its `Comprar` validates only that lot against the Sniper's own thresholds (`SniperEngine.CheckBuy`: the captured lot is intact, market %, a profit after the house cut) and buys exactly that lot through the shared buy flow. The bridge then re-checks the live row: a commodity whose live unit price rose is rejected (`COMMODITY_PRICE_UPDATED`); a non-commodity whose live buyout changed or disappeared is aborted before `PlaceBid` is called (never converted into a bid).

### Sniper groups: expand, buy and prices

- Each item is one group line (name with its auction count, best unit price, best % MKT, best profit). A click on
  the line toggles it: the arrow shows `▾` when expanded and `▸` when collapsed. The group line has **no Buy button**.
- The auctions of an expanded group are listed by unit price, cheapest first (ties: higher estimated profit first).
  The first auction of the group is its cheapest.
- Each auction row has a `Comprar` button with a plain label (no counts). Its enabled state is
  `SniperEngine.CanBuyNow`:
  - a non-commodity auction is always enabled and is bought by its auction id at its whole-stack buyout;
  - a commodity auction is enabled only when it is the cheapest auction of its group; other commodity lots are
    disabled. A commodity purchase quantity is that auction's count.
- Pressing `Comprar` runs `SniperEngine.CheckBuy` first. A failed check shows a notice and buys nothing.
- The scan keeps running while the player buys, expands a group, opens Ver or switches to another tab. It is never
  paused by those actions. A refused step (busy or throttled) waits and sends the same request again instead of stopping;
  closing the Auction House suspends it in place and it continues when the house opens again.
- `SniperEngine.Resume` continues from the last position (category, candidate cursor and pending key batch); it does not
  restart the browse phase. A manually paused scan stays paused when the Auction House closes.
- Captured results are updated in place. A lot keeps its row identity (`auctionID`, else `searchIndex`, else its answer
  position). `MAX_RESULTS` (200) is a hard cap on the list: it keeps the most profitable rows by estimated profit in copper
  after the house cut (`estProfit`, from `Agio.Money.NetAfterCut`). Ties keep an active row over a `stale` one, a lower
  unit price over a higher one, and then the smaller row key; on a full tie an existing row stays over a new one. A row
  whose purchase is in flight (`BeginBuy` to `EndBuy`) is never dropped by the cap; when `BeginBuy` names no row, no
  existing row is dropped while that purchase is open. A dropped row can come back in a later pass if it then belongs in
  the top 200.
- **Only lots that are really for sale (owner request, 2026-12-30).** The list holds a lot only while the latest live answer of
  its item holds it. The Sniper always asks the Auction House itself: a price of a Full Scan, of Agio Sync, of the price
  history or of another addon never adds, prices or keeps a row. Those sources only give the market reference that a live lot is
  compared with (above).
  - When a category's browse ends, every item that still has rows of that category is searched again, first and outside the
    limit of candidates, also when the browse no longer returns it or its price is over the max %. Its rows are `stale` until
    its answer comes.
  - An answer with offers, complete or not, or a complete empty one, removes the rows of the item that it does not confirm. An
    incomplete empty answer, or no answer in time, confirms nothing: the rows of the item are removed too. A category browse that
    is never answered (`browse.watchdog`) removes the rows of that category too, so no row stays that the live Auction House has
    not confirmed. A lot that is still for sale comes back in the next pass.
  - A complete answer that another view asked for (`Ver`, the Buy tab) removes the rows whose lot it does not hold. It never
    adds or reprices a row. For a commodity, a row is kept only when the complete live answer still holds an offer of another
    player at that exact price; a cheaper offer of somebody else does not confirm it. Any complete answer, or incomplete answer
    that holds offers, for the item the Sniper is waiting for ends that wait, whoever asked for it, so its watchdog never removes
    rows that the answer confirmed.
  - When a category browse is sent again (pause and resume, reopened Auction House, or retry), its extra-page count resets so
    all pages of that browse are read.
  - A purchase refused because the lot is gone (`OFFER_GONE`, confirmed by complete results) removes its row, marks the list
    out of date, and shows exactly one toast with the existing `offer_gone` text on every path (commodity, item, Sniper, Buy
    tab), never zero or two. When results are not complete and the live row cannot be confirmed (`ROW_UNCONFIRMED`), it marks
    the list out of date, shows one `row_unconfirmed` toast, and the Sniper rechecks the item instead of treating it as gone.
  - A stale quote (`STALE_QUOTE`, a confirmation whose live quote is no longer active) is not a gone offer: it marks the list
    out of date, shows one `stale_quote` toast, and lets the Sniper search the item live again instead of dropping the row for
    good.
  - A purchase refused by the server with a game error (`GAME_ERROR`) removes the item's rows from being shown as buyable and
    queues a live search of that item ahead of everything else. A lot already sold stays gone; a lot still for sale (for
    example a refusal for not enough money) comes back when the live answer confirms it.
  - Closing the Auction House empties the list, whatever the state of the scan. A category, subcategory or BiS class that leaves
    the scan takes its rows with it at once.
- Sniper and Buy never read each other's answers, except to remove the sold lots of the Sniper list (above): `Agio.AH.Query.SearchOwner` records the module of the last search,
  normalized for both `itemKey` tables and item IDs. The Sniper only reads `sniper` answers; Buy ignores `sniper` ones.
- **Offer limit (`sniperMaxCrowdLots`).** Every item counts, whatever its kind. The count is the offers of other players that
  are under `sniperMaxPct` or within 5 percentage points of the item's best offer, the lots over `sniperMaxPct` included. Each
  offer adds a weight:
  - a commodity offer adds its number of sellers (at least 1);
  - a non-stackable item's offer adds its quantity, the auctions of that one client row (at least 1, and at least its number of sellers);
  - any other offer adds its number of sellers (at least 1).

  More than `sniperMaxCrowdLots` hides the item as normal supply; exactly that number shows it. 0 ("Sin límite" / "No limit")
  hides nothing. Every row of the item takes the count of the newest answer, also when it is lower, so an item shows again
  when its offers drop. A change of the limit applies to the shown list at once.
- **Resale price of a non-stackable item (owner request, 2026-12-28).** Only for an item whose `maxStack` is 1 and that is not a
  commodity; a stackable item, or one whose `maxStack` is unknown, keeps the rule of the market price and the max %. Let `M` be the
  market value the Sniper uses (all prices per unit; own offers never count):
  1. **Ladder.** The offers of other players with a price from 0 to `M`, sorted by price. The units of an offer are those of the
     offer limit (`CrowdWeight`: one row can hold several equal auctions).
  2. **Levels.** Walking up from the cheapest offer, an offer joins the open level when its price is at most 5 % over the lowest
     price of that level; otherwise it opens a new level. A level's price is its lowest price.
  3. **Wall.** The level with the most units among the levels above the cheapest one; on a tie, the cheaper level. A resale must
     compete with it.
  4. **Resale price `R`** is the wall's price, or `M` when there is no level above the cheapest one. It never goes over `M`.
  5. **Normal supply.** When the cheapest level has at least 3 units and at least as many as the wall (or there is no wall), the
     cheapest level is the real price now and the item is hidden. A new answer removes its rows, as it does for any item.
  6. **Margin by price range.** A lot is listed (and bought) only when its price is at most `R * min(max %, allowed(M)) / 100`,
     it is under the max % of `M` as today, and `NetAfterCut(R)` minus its price is above zero. `allowed(M)` is linear between
     these points (copper, `M` in copper): 1s 10 %, 5s 30 %, 10s 50 %, 50s 60 %, 1g 70 %, 2500g 80 %; below 1s it is 10 %, and
     from 2500g on it is 80 %. The points come from a published sniper guide for WoW Classic: a cheap item needs a wider margin.
  7. The estimated profit uses `R`, not `M`; the % of market column stays against `M`. A row keeps `R` (`resale`), and a row
     without it falls back to the market.

  Examples (`M` = 100g; a percentage is of `M`):

  | Offers | Result |
  |---|---|
  | 1 at 50 | listed, resale 100 % |
  | 1 at 50, 30 at 95 | listed, resale 95 % |
  | 1 at 50, 1 at 55, 30 at 90 | both listed, resale 90 % |
  | 1 at 70, 30 at 75 | hidden: resale 75 %, no margin |
  | 10 at 50, 1 at 90 | hidden: 50 % is the normal price |

  The purchase check (`SniperEngine.CheckBuy`) applies the same margin and profit rule to the captured lot, so it refuses a lot
  the list would refuse.
- **Sellers of a lot.** An auction row shows its seller after its quantity (`x3 · Name`). When one row holds several known
  sellers it shows the first name and the rest as a count (`Name +2`). A commodity lot has no names from the client, so its
  row shows the number of sellers (`x3 · 4 sellers`; `1 seller` for one) and nothing when that number is unknown. The
  client's placeholder is never shown as a name, and own lots never appear. Seller names are never written to the log.
- The two thresholds are set in the **Sniper window**. This is the Sniper exception to the configuration rule (`AGENTS.md`): the
  configuration window does not show these preferences. Each button advances one step on a click and writes its preference
  through `Agio.Config.Set`: **% Mercado máx.** (`sniperMaxPct`, default 80 %; steps 50, 60, 70, 80, 85, 90 %) and **Oferta máx.** (`sniperMaxCrowdLots`,
  default 0, shown as
  "Sin límite" / "No limit"; steps 0, 3, 5, 10). The two values share one measured width, and each button sizes to the widest
  label. `SniperEngine` reads them at each use, and a change restarts the scan at once (`CONFIG_CHANGED`). A lot is listed or bought
  only when it leaves a profit above zero after the house cut: a lot that breaks even is refused (`LeavesProfit`, #251).
- The scan selection is three preferences too, set in the **CATEGORÍAS** list of the Sniper window (Core/SniperSelection.lua holds
  their shape and rules; the window writes them through `Agio.Config.ChangeSniperSelection`, the one write path):
  - `sniperCategories` (default: none): `{ [categoryId] = true }`. A category is scanned when its id is `true`.
  - `sniperBisClasses` (default: every class): `{ [token] = false }`. A BiS class is left out when its token is `false`.
  - `sniperSubCategories` (default: every subcategory): `{ [subId] = false }`. A subcategory is left out when its id is `false`.
- The list shows every category of the client, each with its subcategories (or, for BiS Leveling, its classes) under it. A parent
  row expands and collapses on a click on the row itself; its check selects or clears every child, and a child row checks its own
  subcategory or class. The list has **Todas** (All) and **Ninguna** (None) buttons for the whole list at once. The BiS Leveling
  row is always listed, after Weapons and Armor, and always works: it has no SYNC badge and no toast. The categories appear once the Auction House has loaded them.
- **The BiS list (owner decision, 2026-12-25).** The BiS scan works without Agio Sync, for every class.
  - **Without Agio Sync** it scans the short list that ships with Agio (`Agio/Data/BisShort.lua`): gear for levels 55 to 60. For each
    specialization of a class, each slot and each level from 55 to 60, it holds the two best PvE items that a character of that level
    can use, among the ones that can be sold in the Auction House and ask for level 55 or more. PvP rewards and items with no known
    source are not in it. The category is named "BiS nivel 55-60" (en: "BiS level 55-60").
  - **With the Agio Sync list** the scan covers both, each item once: the short list and the longer one, for every level. The
    category is named "BiS Leveling" (en: "Leveling BiS"), as before. The stored list works with the app closed.
  - Every window reads the list through `Agio.PriceEngine` (`GetBisLevelingItemIds`, `GetBisLevelingClasses`,
    `GetBisLevelingItemIdsForClasses`), which joins the two.
  - **The short list is our own calculation (owner decision).** `scripts/gen-bis-short.py` takes the stat weights of each
    specialization and scores every item: each stat, the armor and the damage per second, times its weight. Levels 55 to 59 use
    the leveling weights and level 60 the raid weights. No ranked list of another addon is read. A relic has no stats to weigh, so
    every relic that can be sold counts for its class. Items with random stats and special effects are not scored.
  - The weights and the item stats are data from ForeverDB.net (GPL-3.0), kept by Easy BIS. The file is never edited by hand, and
    its first line is the credit that the license asks for.
- The categories and the BiS classes are checked against the saved preference by the scan at each queue build: a BiS class
  left out filters the next BiS cycle without deleting captured results. A category with subcategories and none of them
  scanned is skipped; when only some are scanned it scans the union of their filters; when all are scanned it scans the
  parent filters. A new subcategory is scanned by default.
- Changing a category, subcategory, BiS class, max % or offer limit (in the Sniper window) while the Sniper runs starts a **new scan** from the
  first queued category with the new selection (status `Nuevo escaneo...`). It cancels the request in flight and its parked
  page, but it keeps the captured results of the categories still scanned: the new scan updates or retires them normally.
- The Sniper tab breathes (`Motion.SetPulse`, ADD overlay with the skin accent, 1.8 s IN_OUT loop) while the engine is
  active, even from another tab. The Full Scan button breathes while the scanner runs and is not dimmed while scanning;
  its cooldown keeps the existing dimmed look. The pulse never changes the button alpha or its text.
- Pricing of a captured auction: a non-commodity stack takes its unit price from the client's `unitPrice` (falling
  back to `price`) and its whole-stack buyout from `price`; it is never priced by a buyout read as a unit price. A
  commodity buyout is its unit price times its count.
- Every captured entry keeps the offer's `searchIndex`, so the bridge's live-row read can use it.

## Pending buy buttons

- The Auction House row buy/confirm button is plain text at rest and while waiting: the label is exactly
  `Comprar` or exactly `Confirmar`, never the `Agio.Kit.StartButtonWait` dots (`.`, `..`, `...`). Labels stay
  plain text: no digits, counters, `%d` or dynamic concatenation.
- The pending state is keyed by `BuyValidation.OfferKey` (auction id, or item + price + quantity when the
  client hides the auction id), never by an array index that rotates on a list refresh. Only one row can
  hold a pending confirmation; starting another releases the previous button back to plain `Comprar`.
- The gate's 5 s safety timeout (`Agio.AH.Gate`) emits `AH_BUSY_TIMEOUT`; the Auction House window calls
  `Coordinator.Reset()`, which clears the pending purchase, so the button never stays
  stuck on an intermediate state after a refresh, a timeout or an aborted purchase.
- The row button is at least 92 px wide (never shrunk by the layout), its label does not wrap and it has
  clean padding, so `Comprar` and `Confirmar` are always readable at the maximum global text scale.

## Buy tab: `Más vendidos` (top sellers)

The Buy tab has two mode tabs: `Categorías` (`Categories`, the default) and **`Más vendidos`** (`Top sellers`), the 50 items with the highest regional sales per day.

- **Shown only with sales data:** the `Más vendidos` tab is not shown at all unless the open house has units sold per day for
  at least one item (from Agio Sync or TradeSkillMaster for the own house; from the Agio Sync houses file or web price file
  for the neutral house). Browse mode (house closed) stays on the own house. Without sales data the Buy list shows only
  `Categorías`, and nothing explains the missing tab. The tab appears by itself when the data arrive (or when switching to
  a house that has them), and disappears when they go away while the window is open. When the saved or current tab is
  `Más vendidos` and there are no sales data, the list shows `Categorías` without changing the saved choice
  (`windowLayout.ah.buyListTab`), and the saved tab comes back when the data arrive. With one tab left, the mode switch is
  hidden and the list takes its room. The same rules apply in browse mode and in every skin and navigation.
- **Source:** only `Agio.PriceEngine` (docs/spec/02): a core function returns the ranking (item key, sold per day, reference
  price, market value) from the market provider data (`GetTopSellers(houseKey)`); the UI never reads the provider or the
  client for it. Ranking: units sold per day, descending, with no price filter (the list is literally the most traded items;
  the player hides the ones that are not wanted). Items without sales data are left out. At the neutral house the ranking
  uses the neutral house's own units sold per day (never regional sales) and keeps the best 1,000 entries. Each house has
  its own cache (per provider data version) and its own warm-up job, never recomputed on every render. The own-house
  ranking and the browse index are not built at login: the first opening of the Auction House or Browse Auction House
  prepares them (with the history addon) in small steps per frame (`Agio.Prewarm.Run`), building the ranking in chunks
  of at most 300 items per frame and then requesting the item data (icon, name) of its first 50 rows. Opening the
  Auction House again warms the open house's ranking (including the neutral one), which does nothing while it is
  cached. Only when the ranking is still missing at the first read is it built at once, synchronously.
- **Hiding:** each row has a discreet eye-off icon (`Agio.Kit.CreateIgnoreButton`, the `eyeoff` glyph of
  `UI/Theme/Icons.lua`) at its right edge that hides that item from the mode; its tooltip is `Ocultar de Más vendidos` /
  `Hide from Top sellers`. The list always shows 50 items: a hidden item is skipped and the next one in the ranking (the
  51st, 52nd, ...) takes its place. Hidden items are remembered for the account (the same kind of stored list as the
  hidden items of the Sell tab).
- **Ocultos icon:** the header line has the same eye-off icon over the icon column, with a count badge on its top-right
  corner (accent fill, dark text, shown only while at least one item is hidden; prototype `.ah-n`). Its tooltip is
  `Ver ocultos (n)` / `View hidden (n)` and is updated on every change. A click opens the hidden view. The icon is not
  shown in the hidden view, which has its own controls (see "Item list header line").
- **Hidden view:** the header line holds the title `Ocultos ·` / `Hidden ·` on the left, and the back arrow icon (`left`, accent colour, tooltip `Volver a la lista` / `Back to list`) over
  the rows' restore icons. The list shows the hidden items, each with an eye icon (`eye`, tooltip
  `Restaurar en Más vendidos` / `Restore in Top sellers`). Items are restored one by one, and a restored
  item returns to its place in the ranking order.
- Hiding is a working action on the list, not a setting: it never appears in the configuration window.
- **Search:** the search box filters the list while the player types, without Enter (each change of the text rebuilds the rows).
  The filter uses the same `Agio.ItemMatch` syntax as the other lists and applies to the 50 rows of the mode.
- **Row:** `icon`, `name`, `price` (the reference price, `Agio.PriceEngine.GetReference`), `% Mkt` (that price as a
  percentage of the market value, the same figure and colouring as the `% Mkt` column of the offers grid) and the hide
  icon. The header line carries the order button (the `Ordenar por` menu, see "Item list sorting") over the % column and
  the Ocultos icon over the icon column (see "Item list header line"). The order only reorders these 50 rows;
  the default order is the ranking.
- **Behaviour:** a click selects the item and loads its offers exactly like a row of the buy lists; the star toggles the
  item in the Favorites buy list like everywhere. An empty ranking while the tab is open (the data have just gone away)
  shows the same text as the rest of the Buy tab for missing market data. The mode label is es/en, the list scales with `uiFontOffset`, and the mode is not a
  preference (session state, returns to the previous default mode when the Auction House closes).
- Covered by tests: the ranking (order, missing data, 50 cap, caching), hiding (the next item fills the slot, restore one
  and all), the row fields, selection and star, the empty state (`scripts/ui_smoke.lua`); the Ocultos icon is the icon
  alone (`tests/ignore_buttons.lua`); the order button over the % column, the strip gap and the header line are checked in
  `scripts/ui_smoke.lua`.

## Buy tab: item list header line

The left column of the Buy tab is: the search row (the search box, which fills the row, then the refresh icon at its right, an icon-only control), the mode switch (`Categorías | Más vendidos`), then the
category tree and the item list (Categorías), or the item list (Más vendidos). Under the mode tabs there is a status strip (22 px)
**only in the search mode**, which shows `Materiales - N obj.` (the materials of a profession search). Categorías and top
sellers have no strip: the content starts right under the mode tabs, and the header line of the item list sits at that top
edge. The lists mode, which the tabs do not reach at the moment, keeps its own controls in that same row. The chosen tab is
saved in `windowLayout.ah.buyListTab` (`"cats"` or `"top"`; any other value reads as `"cats"`); only a click on a tab saves
it, so a fallback without sales data or in browse mode never overwrites it (D16). With one tab left
(no sales data, so only `Categorías`), the mode switch is hidden and the list starts right under the search row.

- **Last category.** The first opening after a login or a reload has no category picked: the item list says "Pick a category to
  see its items." (es: "Elige una categoría para ver sus objetos."). The category picked last is kept for the session, so closing and
  opening the Auction House, or going between Buy and browse mode, lists it again. It is not saved. When the id is not in the
  category tree, no category is selected (`BuyView.lua`, `SavedBuyCategoryId`).
- **Rows of a category.** With the Auction House open, picking a category shows the loading rows until the game answers.
  Items Agio knows are not listed first, and the price history is not read. Only items with stock in the game's answer are
  listed (an entry with quantity 0 is not). The answer comes in pages: the first page is shown, and the next one is asked when
  the player scrolls to about 20 rows from the end (`KnownBrowse`, deps from `BuyView`). A page is drawn once, when it is ready.
  A page that does not come in 6 s, or a refused request, can be asked again after 5 s. A page with nothing new asks the next
  one by itself, at most 5 in a row. For the order, by name the game sorts the whole category by name; by price or % the game
  sorts by price. Each page is ordered in itself and goes after the rows already seen, so a seen row never moves. Choosing an
  order that needs the other sort asks the category again. While the Auction House is open the category tree shows no number
  beside the categories (the number counted known items, not items for sale); browse mode keeps the numbers.
  Browse mode (Ver subasta) and the buy lists do not change: they list every known item. In browse mode the rows are built in
  parts as the player scrolls. The order by name takes the whole category. An order by price or % reads prices, so it works in
  parts: the first 300 items in name order are read and ordered, a few milliseconds per frame, and each next 100 when the player
  reaches them, ordered among themselves (a row already seen never moves). The prices are read once per item and kept until one
  changes (`ListPrices.Stored`), only for a category the player opens: nothing is read ahead, and the price history of the items is
  not kept in memory (`PriceEngine.GetListPrices`).
- **Text search.** With the Auction House open, a single search keeps one `Query.Browse` call: a text whose only non-empty
  part after splitting on `;` and `,` is sent without stray separators, and a full item name containing a comma that matches
  the start of a known name in the index is kept as one search and sent as typed. When the text has several searches (`;` or
  `,`), the matcher takes up to 500 matching items from `BrowseIndex` (wide match, sliced), groups them into batches of 50
  item keys (`Query.REFRESH_KEYS_PER_REQUEST`), and asks the game for their live quotes through the gate with
  `Query.SearchItemKeys`, one batch at a time (never one request per item, never a burst). The next batch is asked when the
  player nears the end of the list, or at once while the list is empty. Each live item appears once with its live quote. An
  item is joined as a known item without a quote ("nobody sells it") only when its batch is **answered**. Matches beyond the
  500-item cap are never listed as unsold. Which answer belongs to which batch is in "Several texts: the batches" below.
  A single search ignores an answer that holds only items of a cancelled batch that still waits for its answer, when one of
  them does not match its text. When all of them match, the quotes are taken and no item is listed as unsold. Any pending
  index search and batch job ends on answer, refusal, timeout, another category, another text, or the Auction House closing.
  Browse mode keeps its index search (see "Browse mode: Ver subasta").
- **Several texts: the batches** (`SearchBatches`, the only owner of this state). The game does not say which question an answer
  belongs to, and it may answer late, twice or never. Each batch is in one of four states:

  | State | Meaning | Leaves it when |
  | --- | --- | --- |
  | not sent | No request of this batch reached the game | The game accepts its request: **sent** |
  | sent | Its request went out and it waits, 6 s at most | It is proved: **answered**. The 6 s end: **lost** |
  | lost | It waited and its own answer was not recognised | It is asked again: **sent**. A late answer proves it: **answered** |
  | answered | What the game sells of this batch is known | Never |

  - **Whose answer it is.** An answer with items of one batch only belongs to that batch, whichever batch is waiting. One with
    an item of no batch, or of two, belongs to another question and is ignored. An answer with no item can only belong to the
    batch that waits. An answer never ends the wait of another batch.
  - **Quotes are always taken.** The items of an answer of a batch are listed at once, also when it comes late, after the job ended,
    or over a row that said that nobody sells the item.
  - **Proved.** A batch is answered when all its items came, or when its full answer lacks some of them and nothing else could
    have sent it. Something else could when an earlier question that could give that answer still has none (it counts as possible
    for 15 s, `BROWSE_LOST_SEC`), or when the answer is the same as the one before, which belonged to something else (the game may
    repeat an event), or when it holds less than another answer of the same request. Then the batch goes on waiting. An answer
    in doubt only for being equal is asked again 3.5 s later, and an equal answer to that new request proves it.
  - **Open questions.** The core keeps which browse queries can still be answered (`Query.OpenBrowsesAtAnswer`, the ones that were
    open when the answer came). A module closes its own query (`Query.CloseBrowse`) as soon as it has its answer or gives it up:
    the Sniper (also on a pause, a stop or a new scan), the check of a clicked item, a price refresh and a batch. The Sniper and a
    single search cannot tell their answers apart, so an answer closes their oldest open query, except when its items were asked
    for by somebody else by their keys (`Query.CloseAnsweredBrowse`). An answer that comes after its module gave up is unknown.
    A single search that another search replaced stays open for its 15 s. A query of another addon is an open question too, with a
    negative number (`Api.OnBrowseSent`).
  - **A late page.** More results of an answer (`AUCTION_HOUSE_BROWSE_RESULTS_ADDED`) prove a batch only when that batch waits and
    asked for the rest of its answer. Otherwise they are a page of an earlier search: only their quotes are taken.
  - **A partial answer** asks the game for the rest of the same batch, at once and before any other batch.
  - **Tries.** A batch is asked 3 times at most. Only a request the game accepted is a try. A refused one (throttle, a purchase, a
    price refresh) is sent again after 0.5 s four times and then every 5 s; after 30 refusals in a row the job ends.
  - **Order.** A lost batch with no answer at all is asked again after 5 s, before the next one. After its last try the job goes on
    to the next batch. A lost batch whose answers were not proved is asked again after the others, 9 s later at the earliest, when
    the earlier questions cannot answer any more.
  - **The end.** The job ends when no batch is left to ask, or after 6 requests in a row with no answer at all. Then the unsold
    items of the answered batches are joined. The items of the other batches that got no quote are never listed as unsold: a `warn`
    toast says how many they are, or, when the list is empty, the list says that the Auction House did not answer (from the first
    batch with no answer on, while the job goes on). If late rows take that text away, the toast tells what is still missing.
  - **Logs** (`ah`): `browse.multi.sent`, `.answered`, `.doubtful`, `.lost`, `.refused`, `.stale` and `.ended`, with the batch,
    the try, the counts and the reason, never the text typed.
- **Click on the open category.** A click on the category already on screen, listed or loading, reads nothing again and keeps the
  list, its scroll and its selection (a class still opens or closes its rows). It is read again when another category is picked
  first, after a text search, or when its query got no answer. `Actualizar` refreshes its prices.
- **Loading rows.** While a list is prepared (a category waiting for the game's answer with the Auction House open, Más
  vendidos while its ranking is being prepared, an order that takes more than three frames, the item index being built, or a
  text search in browse mode) the list box shows rows with no text, an icon square and two bars each, that breathe
  (`OfferGrid.CreateListSkeleton`; steady with the animations off). They end with the list, or with the footer's loading label.
  A list read again because a price arrived keeps its rows.

Above the offers table, on the click-legend line, sits the **`Actualizar ofertas`** (`Refresh offers`) button, right-aligned
with the offers table. It shows the refresh icon, the label and an `R` key badge; its tooltip is "Vuelve a pedir a la
subasta las ofertas de este objeto. Atajo: tecla R" (en: "Ask the auction house again for this item's offers. Shortcut: R
key"). A click calls `Agio.AH.Refresh.RequestRefresh(Agio.Enums.RefreshSource.BUTTON)`, the same path as the `R` key, and
reloads only the selected item's offers. The title bar has no `R` button. The button is hidden in browse mode and blinks in
the skin's red while the offers are stale (`BuyView:SetOffersStale`). While the game is not taking requests (busy or
throttled) for more than a brief moment (0.35 s, so short waits do not flicker), the button dims and the reason shows beside
it (`La subasta está ocupada. Podrás actualizar en un momento.` / `The auction house is busy. You can refresh in a moment.`).
Clicking the dimmed button neither loses nor repeats a request. It comes back by itself when the game is ready again, and if
the game stays throttled for more than 8 s (`Gate.THROTTLE_STUCK_SECONDS`), the gate tries the waiting request once instead
of waiting without end. Player searches keep their place ahead of background refreshes.

The **header line** sits directly above the item list box (18 px high) and has the width of the rows: its right edge
follows the rows' right edge, which is 9 px inside the box while the scrollbar is shown and 1 px inside it otherwise.
Its controls are the order button and the icon controls of the rows:

- **Columns.** The rows and the header line take their horizontal offsets from one shared definition:
  `BuyNavPanel.COLUMN` (the constants) and `N.Columns(topMode)` (the offsets of the current list). Offsets are measured
  from the right edge inwards. The header controls are anchored with the same offsets as the row controls, so a header
  stays over its column at every text scale and with or without the scrollbar.
  - **Price** column: the price text of each row is right-aligned, left of the % column. The header line has no price
    header: the columns are item, price, % (last).
  - **% column** (every list; each row carries `marketPrice` from `Agio.PriceEngine`, `market` with no fallback, set when
    the row is built; no market leaves the cell empty): values are right-aligned 25 px from the row's right edge. The column has a fixed
    slot as wide as the value `9999%`, measured at the current text scale, so the price column does not move from row to row.
    The order button is right-aligned on the same edge.
  - **Icon** column: the hide icons of the rows (top sellers) and the Ocultos icon sit 3 px from the row's right edge,
    in a 16 px click area. The column has no header text.
- **Order button.** One button (`Ordenar por`) shows the current order's name and, while an order is active, a single arrow
  head without a shaft pointing up (ascending) or down (descending) that replaces the chevron; with the list's own order it
  keeps the chevron-down, dim, 11 px. Its click opens the order menu (see "Item list sorting"). It is the only sort control
  of the Buy header line.
- **Hidden view of top sellers.** The header line holds `Ocultos ·` (left), `Volver` over the icon
  column (right), and the order button.
- Every header label and button is a scalable text (`Theme.CreateText`) or a button sized to its label, and the header
  re-lays out when the text scale changes.

## Item list sorting (Buy and Sell)

The item lists of the **Buy** tab (categories, search results and top sellers) and the bag list of the **Sell** tab each
have one order menu in their header line. They save their last chosen order and direction in the window layout
(`windowLayout.ah.itemOrder` / `itemOrderDir` for Buy, `windowLayout.ah.sellOrder` / `sellOrderDir` for Sell), so the
selection survives closing the Auction House and reloading the client; an unknown stored order reads as Manual, and a
saved order from an earlier version without a direction reads as ascending. The quick buy list keeps its own saved order
(`windowLayout.quickList.order`), ascending only. None of them writes a configuration preference.

- **Buy and Sell order menu.** The order button (`Ordenar por`, see "Buy tab: item list header line") opens a menu with the
  header `Ordenar por` and the entries `Nombre`, `Precio` and `% del mercado`, after the list's own order (the default) where it
  has one: `Ventas` (en: `Sales`) in `Más vendidos`, the ranking, and `Manual` in Sell and in the materials of a profession.
  The categories, in Buy and in browse mode, have no such entry: with the default saved they are listed by `Nombre`.
  Choosing an order always starts ascending; choosing the same order again turns it to descending, and once more to ascending.
  An arrow head without a shaft shows the direction on the button (replacing the chevron) and on the active entry of the menu
  (up for ascending, down for descending). The list's own order has no direction and keeps the chevron. One order is active at
  a time, and the button shows its name. The texts are the `ahorder` strings, shared with the quick buy list, which has the
  same menu (`Agio.MODULES.ItemListSort.ORDERS`).
- **Sell tab: sort toggle.** `Precio` / `Price` (`Agio.UI.ItemSortToggles`) is small muted text in the header line of the
  bag list, like a column header: no frame and no button background. Its label is right-aligned and keeps its place; a dimmed
  dash shows while the list keeps its order, the sort arrow when active (`↑` ascending, `↓` descending). Each click cycles
  ascending, descending and off.
- **Name** is the item name with accents and case folded (`Agio.ItemMatch.Normalize`); an item without a name goes last.
- **Precio** is the minimum offer price the row shows (`ListPrices.Shown`: the live minimum of the session, else the stored
  minimum buyout). An item without a minimum goes last. **% del mercado** is that minimum over the market value
  (`PriceEngine`, `market`), the % the row shows; an item without a market value goes last.
- **Sell, % of market:** the price read in this visit, else the latest lowest of the open house, over the market value. An item with
  neither goes last.
- **New prices.** While a price refresh runs, the prices change in place and no row moves (Buy, Sell and the quick buy list); the list is
  ordered once, when it ends. The rows on screen whose item changed place fade in quickly (0.18 s, `OfferGrid.NewOrderFade`); the
  others stay still, and the rows off screen are ordered at once. A scroll, another list or another order fades nothing, and with the
  animations off there is no fade.
- The selected item stays selected when the order changes, and its row stays visible (the list scrolls to it).
- Each tab has its own control and its own state. Every visible text is es/en; the control scales with `uiFontOffset`.
- Covered by tests: each order of the Buy menu (`tests/item_list_sort.lua`, the order texts and the sort rule), the Sell
  toggle, accent/case-insensitive names, ties, items without a value, selection kept, the saved Buy and quick-list order
  restored on the next open, that the Sell toggle is session-only, and that no preference is written (`scripts/ui_smoke.lua`).

## Favorites (★ Favoritos)

- Favorites is the fixed account buy list (`BuyLists`, owner decision D17): id `"favorites"`, always first in
  `Agio.db.shoppingLists`, its label from i18n (`Favoritos` / `Favorites`), no saved name and no account/character scope. It
  replaces the old Favorites tab of the Buy tab (the Buy tab has no Favoritos mode: only Categorías | Más vendidos).
- **Star:** the star of the selected item and of the list rows reads `ShoppingLists.IsFavorite` (the Favorites list root and
  groups) and writes `ShoppingLists.SetFavorite`: adding puts the item in the Favorites root; removing takes it out of the
  root and every group. The click toasts "<item> añadido a Favoritos." / "<item> quitado de Favoritos." and emits
  `AH_LISTS_CHANGED` so the buy lists window follows. It never calls the client's favorites, which are never read or written.
- **Ribbon (#250):** the ribbon of a row marks a favorite: filled when the item is in Favorites, shown on hover otherwise. It is
  on the Comprar lists, on the Favoritos rows of the quick list and on the Vender bag rows (never in the ignored view). A click
  toggles the item and never starts a drag. The undo is the session undo of the `Listas` menu (`Deshacer: Quitar <item>`):
  the toast has no buttons. The code is `Agio_AH/UI/FavoriteRibbon.lua`.
- **Editing:** Favorites is edited as text like any list; its name is ignored in the text and its translated label stays.
  It cannot be renamed or deleted, and its name in either language is reserved for lists and groups. A Favorites group's
  items stay favorites and move to its root when the group is deleted. The history relevance source `ah.lists` covers the
  Favorites root and its groups (there is no separate `ah.favorites` source).
- **Data:** the favorites store contains no example items; old saved favorites are converted at install time outside the
  addon. Covered by `tests/buy_lists_favorites.lua`, `tests/buy_lists.lua` and `tests/quick_buy_list*.lua`.

## Action button labels (strict)

- **Strict rule for Auction House buttons (`Agio_AH`):** the **Comprar** and **Confirmar** buttons of the Auction House window show plain text only, with no numbers, selection counters or dynamic quantities. Formats such as `Comprar (N)`, `Comprar xN` or `Confirmar (N)` are forbidden, as is concatenating or formatting a counter into those labels.
- `_defaultLabel` is always `"Comprar"`, and the pending commodity-buy state of the same button is always `"Confirmar"`. Selected or purchasable units are shown in the quantity field, in the Flip Radar summary bar or in a tooltip, never in the button text.
- The dialog title (`Confirmar compra`) is a title, not a button, so it is not covered. Informational totals and prices elsewhere in the window do not change under this rule.
- Covered by `tests/ah_buy_rules.lua`, which fails if any file listed in `Agio_AH.toc` builds a `Comprar`/`Confirmar` label again with digits, `%d`, parentheses/brackets or a concatenation.

## Buy & Sell Workflows

- **Comprar:** the left column (the search row, the mode tabs `Categorías | Más vendidos` and the item list); live offers + Flip bar in the center; docked `SideChartPanel` (with its compact period picker) on the right.
- **Vender (2-click fast flow):** Sellable bag items on the left, each with the units its bags hold (`x<n>`, from `Agio.Inventory`, see below); compact single-row posting strip on top (`[Cant][Máx] [g][s][c] [2h/8h/24h] [Publicar]` + net micro-line); wide live competition table below with Flip bar and direct `Comprar` button; **normal click on a row copies its exact price with ZERO automatic undercut**; docked `SideChartPanel` on the right.
  - **"Tu precio" / "Your price" line (#264).** The line marking where the player's posting lands takes a thin slot of its own, exactly as tall as its tag (16 px at the default text size, growing to fit the tag text at larger text sizes), never a full offer row. The rule runs through the middle of the slot and the tag fills it with no extra space above or below. Rows keep their height; rows below the line shift down only by the slot height, and the visible count, scroll range and wheel account for that height so the last row is never cut and the list never scrolls past its end. The line takes no click and passes the wheel to the list. First, middle and last positions sit above the first row, between offers, or below the last row with no overlap against the header, rows or list edge. The 0.22 s slide on row click stays.
  - **Posting row layout (`LayoutPostBar`).** Quantity, `Máx`/`Max`, unit price (`g`/`s`/`c`), duration (`2h`/`8h`/`24h`) and `Publicar`/`Post` stay on one line in that order, with the button right after the duration. At the default width and text size they keep the prototype sizes and 10 px gaps. When the column is narrower than the full row, room is given up in this order: gaps down to 6 px, the button's spare padding, the quantity and price field widths down to what their longest real values need (at least 4 digits for quantity, widened for the selected item's stock when larger; `Money.MAX_GOLD` for gold, `99` for silver and copper — no cut digits), and last the button itself, which goes through three forms (owner request, 2026-12-30): icon and text, text alone, icon alone. With the icon alone the button is square (30 px), its tooltip names the action (`Publicar`, or `Confirmar` while the second click is awaited; the reason of a disabled button follows it), and the awaited second click shows the check icon instead of the send icon, so the two steps are never confused. `Publicar` and `Confirmar` share the width of the wider label in every step so the button never moves or resizes when armed. Wrapping `Publicar` to a second line under quantity is only a last resort when even the line with the icon alone cannot fit (the narrowest columns: default window with widest bags, `271 px`; minimum window `900 px` with default bags, `277 px`; minimum window with widest bags, `269 px`). When wrapped, the button restores its default padding and send icon, and only the first line (without the button) is squeezed to fit the column. The layout re-runs on `SetColumnWidths`, `postBar` width changes (`OnSizeChanged`), font changes (`Theme.OnFontsChanged`), selected item or stock changes (`SyncPostQtyMax`), and `OnShow`.
- **Mis Subastas** (My Auctions): owned auctions. The section title `Mis Subastas` (`My Auctions`) has the totals as a plain subtitle right under it: `En camino: <G S C> · En venta: <G S C>` (`In transit`, `Listed`). `En camino` sums the net gold of sold auctions (`saleStatus == 1`) after the 5 %/15 % cut; `En venta` sums the active listings. Each total explains itself in a tooltip and is not clickable. The filter bar below holds the `Todas | Activas | Vendidas` (All | Active | Sold) segmented filter, the counts `Activas: N · Vendidas: N · N undercut · N más barato · N sin escanear · N sin datos` as plain text (before a scan every active auction is `sin escanear`; when the line does not fit it becomes `N activas · N vendidas`, then hides) and the `Undercuts` button at the right. Columns: `OBJETO` (`ITEM`), `CANT.` (`QTY`), `UNITARIO` (`UNIT`), `TU PRECIO` (`YOUR PRICE`, the stack total), `TIEMPO` (`TIME`), `ESTADO` (`STATUS`). Sold rows show `Vendido` (`Sold`) in the positive token, Amounts keep their quality colour and remain legible (no native grey/disabled look) and hide the `Cancelar` action. Active rows show their scan state (see "Undercut scan" below) and `Cancelar`. When item key info is not ready yet (or returns `""`, `"..."`, or Unicode `"…"`), both browse (`ResolveItemDisplay`) and owned (`GetOwnedList`) rows fall back to the client's cached item name and quality (`Agio.ItemInfo.Name`, `Api.GetItemDisplay`, then `"Objeto #<id>"`). `AuctionsView` applies `Theme.FitText` inside `LayoutColumns()` with the resolved column width so names are never cut using a stale or zero width. `ITEM_KEY_ITEM_INFO_RECEIVED` and `GET_ITEM_INFO_RECEIVED` schedule a single deferred redraw per burst while the view is shown, do nothing while hidden, and send no auction house request.

**Cancelling in Mis Subastas.** The `Cancelar` button of an active row (`Post.Cancel`, `AuctionPostService.lua`) asks first when
Ask Mode is on: the dialog `Cancelar subasta` reads `Se cancelará la subasta de <item> (<n> uds.). Confirma para cancelarla.`
and adds the known deposit when there is one. With Quick (Ask Mode off) one click cancels at once, with no dialog. The
cancellation is recorded in accounting only when the server accepts it.

## Owned stock in the Auction House (`Agio.Inventory`)

The owned counts of this window are read through `Agio.Inventory` only (`docs/spec/01-CORE-API.md`, "Inventory contract").

- **Side chart stock line** (`SideChartPanel`, under the item name): the units of the logged-in character by source,
  `Agio.Inventory.GetBreakdown(itemKey)` (character scope), for example `14 bolsas · 8 banco`. A source with no units is
  left out. A stale or missing source is stated after the counts with its age (`bolsas: hace 4 días`, `sin datos: banco`),
  in the same wording as the item tooltip. With nothing to show the line is empty. The alts and the account total are
  not in this line; the item tooltip shows the account total.
- **Sell list** (`SellView`, bag rows): the row shows the units of the bags source of the logged-in character
  (`GetCount(itemKey, { scope = "character", sources = { "bags" } })`); `—` when the bags were never captured. The rows
  themselves and the posting still come from the sellable slots (`Agio.AH.Post.ScanSellableBags`, which owns the
  bound/valid-slot rule). The displayed count can differ from the sellable count when the same item is also bound in a bag;
  the posting itself is unchanged. The list redraws when the bags source changes (`INVENTORY_CHANGED`).

## Grid alignment (strict)

- Every tabular grid with a header row aligns **its numeric cells to the right**: the Buy offer grid, the Sell competition table, `Mis Subastas`, the Sniper results, the Profit Advisor and the offer-columns preview of the configuration window.
- **Every column header is centered** in its column. The Buy/Sell and configuration-preview headers keep the column width and only change their justification; the `Mis Subastas`, Sniper and Profit Advisor headers get a measured band so the centered label sits over its cells.
- The item/name column has its own rule: **left in `Mis Subastas`** (`OBJETO` header and item name, so the player reads their own auctions from the icon) and **right in the Sniper and the Profit Advisor** (the name hugs the numbers). The Buy/Sell grids have no name column: the item is the title above.
- The alignment is a **single variable**, not a literal repeated in every window: the core accessor `Agio.Kit.GetGridTextAlign()` returns the value every numeric cell reads and `Agio.Kit.GetGridHeaderAlign()` returns the value every header reads. Today they return the hard-coded constants `"RIGHT"` and `"CENTER"`; when they become preferences, the accessors will read the configuration and every grid will re-lay out on `CONFIG_CHANGED` / `Theme.OnFontsChanged`. The only fixed exception is the `Mis Subastas` item column, which stays `"LEFT"` so the player's own items start next to the icon.
- `OfferColumns` applies the cell value to all ten columns (`mktPct`, `owners`, `qty`, `price`, `flip`, `total`, `cumQty`, `vendorDiff`, `roiPct`, `histPct`) and the header value to their labels, so Buy, Sell and the configuration preview never disagree.
- `AuctionsView` centers the `OBJETO` header, left-aligns the item name after the icon and keeps `CANT.`, `UNITARIO`, `TU PRECIO`, `TIEMPO` and `ESTADO` cells right-aligned. The Sniper centers `OBJETO / SUBASTA`, `% MKT`, `PRECIO` and `GANANCIA`, and right-aligns the item/auction name under its header. In both grids the icon stays at the left edge of the row.
- Buttons, status and summary labels, chart text and the selection lists (Sniper categories, mail contacts/alts) are not grids and keep their own alignment.

## Owned auctions: sold rows and gold in transit

- `Agio.AH.Query.GetOwnedList()` reads `C_AuctionHouse.GetOwnedAuctionInfo` and stores `saleStatus` (from `info.saleStatus`, or `info.status` on the Forever API): `0` = active, `1` = sold with the payment pending in the mailbox. Both states are returned; cancelled/unknown states are not listed.
- On 3.3.5a (`GetAuctionItemInfo("owner", index)`) the buyout is the **total price of the whole stack**. The query service stores it as `totalPrice` and derives `unitPrice = floor(totalPrice / max(1, qty))`; nothing multiplies `buyoutPrice * count` again.
- `Modules/OwnedAuctions.lua` is the pure rule set: `IsSold`, `Filter` (`all` | `active` | `sold`), `Gross` (stack total; legacy rows fall back to unit price x quantity), `UnitPrice`, `Net`, `InTransitTotal`, `ContentAlpha` and `HighlightAlpha`. `Net` calls `Agio.Money.NetAfterCut` with the cut of the house open now (15 % at the neutral house; 5 % at the player's own house or while the Auction House is closed), read live; no cut constant is duplicated.
- `InTransitTotal` sums only sold rows (one cut per sold stack) and is formatted with `Agio.Money.Format` (G S C) in the `En camino: ...` total of the subtitle.
- `AuctionsView` shows `TU PRECIO` (stack total) and `UNITARIO` (`floor(total / count)`) as separate columns next to `CANT.`.
- The owned list is requested with `Agio.AH.Query.QueryOwned(reason)`, sorted by time remaining (`Enum.AuctionHouseSortOrder.TimeRemaining`, as the client requires). The request passes the gate as kind `owned`: refused while the Auction House is closed; while the client is throttled or a purchase is in flight it waits (one pending request, the latest reason wins), is re-checked every `Query.OWNED_RETRY_SECONDS` (0.5 s) and is sent once the client is ready; it is given up after `Query.OWNED_RETRY_TIMEOUT_SECONDS` (15 s) and dropped when the Auction House closes. Logs under `ah.query`: `owned.query.sent`, `owned.query.parked`, `owned.query.failed`, `owned.query.gave_up`, `owned.query.dropped`, `owned.query.unavailable`; every read logs `owned.read` (`reported`, `rows`, `active`, `sold`, `unread`, `dropped`), and rows with a sale status other than 0 or 1 log `owned.status.unknown` with the statuses the client sent.
- A sale system message (`ERR_AUCTION_SOLD_S`, matched through `Agio.Strings.ClientPattern`) while Mis Subastas is shown queries the owned list again one second later (`CHAT_MSG_SYSTEM`, `owned.sold_message`). A hidden view refreshes when it is shown.
- Sold rows use a soft content alpha (`OwnedAuctions.SOLD_CONTENT_ALPHA = 0.65`) on icon, name, quantity, unit price and total while keeping their quality colour (never WoW's dead grey). `Vendido` and `En camino` stay at alpha 1 in the positive green token, the cancel action is hidden and mouse-disabled, and every reused row restores alpha 1 for active auctions.
- `Modules/UndercutScan.lua` skips sold rows in `Build`, `Status` and `Summary`: there is no live listing left to compare.
- Covered by `tests/owned_auctions.lua`: status detection, the three filters, net math of the open house's cut on the stack total, unit price derivation, in-transit totals, row alpha and the undercut-scan exclusion.

## Undercut scan (Mis Subastas)

- The `Undercuts` button starts the scan and reads `Stop` while it runs; a second click stops it. It scans the distinct items of the active auctions. An item is identified by `itemID`, `itemLevel` and `itemSuffix`: two auctions share one search only when the three match. Sold auctions are not scanned.
- One item search is in flight at a time. The next one is sent when the answer arrives: `ITEM_SEARCH_RESULTS_UPDATED` for items, `COMMODITY_SEARCH_RESULTS_UPDATED` for commodities. An answer is read for the item it names only; a result of another item is ignored and does not move the scan.
- The offers are read with `Agio.AH.Query.GetSearchOffers(itemKey, nil)`. A read counts only when it has at least one priced offer. An empty or unpriced read is a failed read, never a scanned item.
- Each search in flight has one watchdog of 8 seconds. If no answer arrives in time, or the read fails, the same item is searched once more (the step is not skipped). If that second attempt also fails, the item is marked as having no data and the scan moves on.
- A throttled or busy client parks the step, with no timer, and the same item is sent again on `AH_THROTTLE_READY`. The scan ends silently (its parked step and its watchdog are dropped) when the Auction House closes, the tab is left, the view is hidden or the Stop button is pressed.
- Second pass: when the first pass ends, every item still without a priced result is searched once more, with one attempt each.
- Final notice: `Escaneo terminado: N escaneados, M sin datos.` (`Scan finished: N scanned, M without data.`). It is a warning when M is above zero.
- Row states in `ESTADO` (`STATUS`): `Más barato` / `Cheapest`, `Undercut`, `Sin escanear` / `Not scanned` (the item has not been reached yet), `Sin datos` / `No data` (the item could not be read) and `Vendido` / `Sold` for sold rows. The summary line counts undercut, cheapest, not scanned and no data.
- While a scan runs, the owned list is not requested from the server (after a sale message, a cancellation, a quick refresh or a tab change). The request is made once when the scan ends. The rows keep the list they show.
- The scan logs under `ah.auctions`: `undercut.scan` (start), `undercut.step.sent` and `undercut.step.read` (debug: `idx`, `total`, `key`, `pass`, `attempt`, `commodity`, `offers`, `outcome`), `undercut.result.other` (debug), `undercut.watchdog`, `undercut.step.retry` and `undercut.step.nodata` (warn), `undercut.pass`, `undercut.done`, `undercut.parked`, `undercut.refused`, `undercut.retry`, `undercut.retry.cancelled`, `undercut.step.cancelled`, `undercut.stop` and `owned.deferred`.
- `Modules/UndercutScan.lua` is the pure rule set (identity, passes, reads, states and counts). Covered by `tests/run.lua` (UndercutScan cases), `tests/owned_auctions.lua` and the undercut groups (U and W) of `tests/ah_browse_retry.lua`.

## Item tooltips unified with `Agio_Tooltips`

- **One icon chain for every window.** `Agio.ItemInfo` (the core owner of item metadata) resolves icon
  textures for the whole addon: `GetItemIcon(itemID)`, `C_Item.GetItemIconByID(itemID)` (only when the
  client exposes it), `C_Item.GetItemInfo(itemID)` (10th return, or the `icon` field when it returns a
  table), `GetItemInfo(itemID)` (10th return), `GetItemInfoInstant(itemID)` (5th return) and
  finally the icon the item already carries. Every value passes the strict validation of
  `ItemInfo.ValidIcon` (`nil`, `0`, `""` and whitespace-only strings are rejected), so an offer, a bag
  item, a favourite, a Sniper lot or a `History365` metadata row can never hand an empty icon to a
  texture. `C_Item.GetItemIcon(itemID)` is **forbidden**: on Forever `16001` it requires an
  `ItemLocation` and raises `Usage: local icon = C_Item.GetItemIcon(itemLocation)` (the same trap fixed
  for item links in `Agio.AH.Api.GetItemLink`). No `ah.chart / item.iconCItem` entry may appear in
  `AgioLogDB`.
- **`SetTexture` is verified, not trusted.** `SideChartPanel` applies the candidates one by one and
  reads the result back with `iconTex:GetTexture()`; a `nil`, empty or `0` read-back moves on to the next
  candidate. The icon texture lives on `iconHolder`, a plain child frame of `iconBox` (no backdrop,
  inset 1 px, `FrameLevel` = `iconBox` + 3) in the `OVERLAY` layer with alpha 1, so no skin backdrop or
  skin layer can cover it; it is cropped with `SetTexCoord(0.08, 0.92, 0.08, 0.92)`. The first time an
  item's icon is applied, `SideChartPanel` writes one `debug ah.sidechart icon.diag` log line (candidate
  count, applied value, `GetTexture()` read-back, shown, alpha, size, level) to diagnose a missing icon. When nothing resolves, the guaranteed placeholder
  (`Interface\Icons\INV_Misc_QuestionMark` / `134400`) is applied, so the header never shows an empty
  black box. `GetItemIcon(itemID)` is therefore the first link of a chain, never the only one.
- `ShoppingLists` starts with the fixed Favorites list only: no example shopping lists or favorites are injected into `AgioDB` (the mock catalog is never read); `Config.lua` keeps `shoppingLists = nil` as the default.
- Blizzard's own expand/collapse buttons and checkboxes are untouched: `NativePanels` only parks `AuctionHouseFrame`/`MailFrame`, and the theme engine paints only Agio's own frames and buttons (hover included), with no hook on Blizzard's.
- Every item hover in `Agio_AH` (offer rows, item list rows, bag rows, competition rows, owned auctions, Sniper groups and the side chart header) calls `Agio.Kit.ShowItemTooltip(owner, item)`. It runs `GameTooltip:SetOwner(..., "ANCHOR_RIGHT")` and then, in order: `SetBagItem(bag, slot)` for bag items, `SetHyperlink(itemLink)`, and `SetItemByID(itemID)` / `"item:<id>"` while the link is not cached.
- That means `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ...)` in `Agio_Tooltips` decorates the tooltip with exactly the lines enabled in **the Tooltips page of the configuration window**: the AH adds no price line of its own (market, minimum, history, demand, NPC vendor) and never reads the tooltip preferences.
- The PrettyTooltip v1.4.2 coexistence rules hold unchanged: no overlay `FontString`s, no deferred timers, no `GameTooltip.Hide` hook, `issecretvalue` guarded.
- Covered by `tests/ah_tooltips.lua`.
- Items the Auction House cannot take get no Agio tooltip line at all (`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`, Tooltips).

## Scalable text (strict)

- Every visible `FontString` is created through `Theme.CreateText` / `Theme.Text.Create` (or `Kit`'s text helper, which delegates to it). Window code never calls `SetFont` / `SetFontObject` with a fixed size; `Theme.Text.Apply` adds the global `uiFontOffset` and `Theme.RefreshFonts` re-applies it to every registered text.
- Text that changes at runtime or shares a horizontal band with another control is measured with `GetStringWidth()` and re-laid out through `Theme.OnFontsChanged` (plus `Theme.OnChange` for skin/font changes). Buttons, segmented controls and containers size themselves to the text and keep a gap, so the maximum text scale (offset 4) never truncates or overlaps the `En camino: <G S C>` total.
- The bottom progress bar of the window measures its label, and `AHFrame` re-lays it out on every change of the text scale
  (`Theme.OnFontsChanged`), of the strip's width (its `OnSizeChanged`) and of the gold text. The label is cut with `…` by
  `Theme.FitText` (whole UTF-8 characters and whole client escape sequences, see `Theme.FitText` in `docs/spec/01-CORE-API.md`) when the room is short; a bar with less than 60 px of room is hidden.
- `Kit.CreateSegmented` follows this rule: its labels are registered Theme text, each button is auto-sized from `GetStringWidth`, and the whole control re-measures on every global font change.

## Market marks (#216, #217, #224)

- **Sniper slow label (#216):** a group row shows the core warning badge (`badge.warn`) `Lento` / `Slow` right after its lot
  count when `PriceEngine.IsSlowSeller(salesPerDay)` is true (`0 < salesPerDay < 1`). With no sales data nothing is shown.
- **Side chart (#217, #224):** the best time to buy and the player's own sales are rows of the side panel's block (see
  "Side panel"). The side chart logs at `debug` level (`ah.sidechart`, `demand.resolved`) which source answered (without
  player or item names).

## Open points (not confirmed in game)

- **Sniper commodity Buy, cheapest lot.** The reported symptom (the cheapest commodity lot cannot be bought with its
  own Buy button) is not reproduced offline or in game. The four causes found in code (the expansion pause not
  resumed, commodity lots sent as plain offers, the live row found only by auction id, stack prices read as unit
  prices) are addressed as described above. In-game confirmation is pending. The rule in `CanBuyNow` uses the
  cheapest auction of the captured group, while the client's commodity purchase fills from its current cheapest
  listing; if the group is stale, the bridge price guard should reject the purchase. Not verified in game.
- **Collapsed group Buy button.** Not built. The collapsed group line has no Buy button; the owner has not decided
  whether it should also offer the cheapest lot.
- **Stack-count control (Sell).** Not built. The Sell tab has one quantity field per posting; the requested
  "maximum number of stacks" is undecided.
- **Empty `Cant` box.** Posts one unit (see "Selection sets the default" above). It is not part of the change
  requirements; the owner should confirm it is intended.
- **Offline test gaps (Sniper).** The captured entry built by `ProcessSearchResults` (`searchIndex`, stack unit price
  and buyout) and the expand/collapse view have no offline test.
- **Behaviour not yet confirmed in game.** Client-queued rapid commodity purchases and `AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED`
  handling, the stale `R` look, the Buy list refresh after a Full Scan and the reload after a confirmed purchase are
  implemented and covered offline. Check each one in game on Forever.
