# 10 - Deals (`Agio_Deals`)

## Scope

`Agio_Deals` is the optional cross-house Deals addon (`Agio_Deals/Agio_Deals.toc`, `## Dependencies: Agio`,
`## OptionalDeps: Agio_AH`). It lists the items that are worth buying in one auction house and reselling in the other, on the
house prices that Agio reads. Nothing is bought and nothing is written to the saved data: the window only lists the trades, and
a click loads the item in the open Auction House.

Files:

- `Core/DealsModel.lua`: `Agio.Deals.Model`, the rules (rows, directions, currency, age, filters, sort). Pure logic.
- `Core/DealsStrings.lua`: `Agio.Deals.Strings`, the texts of the module (the `deals` namespace) and the composed texts
  (direction label, age text).
- `UI/DealsWindow.lua`: `Agio.UI.DealsWindow`, the window.
- `Deals.lua`: the entry point. It registers the `/agio deals` subcommand and listens for `HOUSE_PRICES_UPDATED`.

The options are in the configuration window, page Deals (`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`). The module switch is the
addon itself, like every module (`docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`).

## Entry points

- `/agio deals` opens or closes the window. No chat output: a failure shows an error toast.
- The Deals page of the configuration window (`/agio config`).
- **Guided tour:** the Deals window has a tour covering its main zones. It starts by itself once after the welcome is finished and can be run again from the title bar `?` button; see "Guided tour" in `01-CORE-API.md`.

## Prices and houses

- Every price is read through `Agio.PriceEngine`. The module reads no other price source.
- The house data is the one the Agio Sync app writes. `Model.Availability()` reads `PriceEngine.GetHousesAvailability()`:
  the sync connection, the three houses (Horde, Alliance and Blackwater) and the age of the file.
- A direction lists rows only when both of its houses have prices (`Model.DirectionReady`). The prices come from the player's
  own scans or from the Agio Sync file; Deals opens and works without Agio Sync. With no direction ready the list is empty and
  its empty state says: "Haz un Full Scan en las dos casas para comparar sus precios." (en: "Run a Full Scan in both auction houses to compare their prices.")
- The houses are named for the player's faction: the faction house is "Horde" or "Alliance" and the neutral house is
  "Blackwater".

## Directions

A direction is a pair of houses. There are two:

| Key              | Buy at            | Sell at           | Label (example)      |
| ---------------- | ----------------- | ----------------- | -------------------- |
| `neutral_to_own` | Blackwater        | the faction house | `Blackwater → Horde` |
| `own_to_neutral` | the faction house | Blackwater        | `Horde → Blackwater` |

- The label is built from the house names and a chevron texture (`Media/chevron_right.png`) drawn inline at the text height. The
  game font has no arrow character, so the arrow is never a text character.
- Both directions are on by default. The configuration window can turn each one off, but never the last one on
  (`Model.CanDisableDirection`); a refused change is logged as `config.direction_refused`.
- When only one direction is on, the route picker of the window lists only that direction.

## Rows

Each row is one item and one direction.

- **Buy price:** the lowest reading of the source house. An item with no buy price has no row.
- **Sell price:** in the destination house, which must have a current listing of the item: the lower of its lowest listed price
  and its typical price, or the lowest when there is no typical price. The row keeps which one it used (`sellSource`: `lowest` or
  `typical`).
- **Nobody sells it, no row (locked by the owner, 2026-12-24).** An item that nobody sells now in the destination house is not
  listed and no search shows it. The typical price alone never makes a row.
- **No offers, no row, in every house.** An item found without offers in the open house, whichever it is (a click on its row, a
  price refresh, a browse or a Full Scan), leaves the open list at once, both when the house is the one to buy in and when it is the one to
  sell in. It comes back when a later price of that house is read. If it was the selected row, the aside goes back to empty.
- **Net:** the sell price after the cut of the destination house (`Money.CutPctFor` / `Money.NetAfterCut`).
- **Profit:** net minus buy price. **Margin:** profit divided by buy price.
- **Sales:** the units sold per day in the destination house (`salesPerDay`, unknown when the house has no sales data).
- **Age:** the older of the two prices' exact ages.
- The deposit is not deducted from the profit. The window footer says so.
- **Only current prices.** A row is listed only when both its buy price and its sell price have an exact age of **10 hours or less**
  (`Model.MAX_AGE_SEC`). A price with no exact time (only a day, or no date) is not current, so its row is not listed.
- A row is marked stale when the price engine marks its buy lowest, or its sell lowest when the row sells at the lowest,
  as stale. A stale age cell is drawn in the warning tone, and the tooltip says the data is older than 12 hours.

### Building the rows

- The rows are built in steps by a timer (`C_Timer`): at most 300 keys and about 8 ms per step, so the client does not stall.
  Without a timer (the offline tests) the build runs at once.
- A build is cancelled when the window closes. A failed build logs an error and keeps the rows built so far.
- Only the rows with a profit above 0 are kept by the build.

## Filters and kinds

- **Section** (the three sections of the window, labels `Componentes`, `Equipamiento` and `Otros`): `Componentes` keeps the
  Trade Goods, `Equipamiento` the weapons and armor, and `Otros` every other item. The kind comes from `Agio.ItemCatalog.Kind`.
  An item whose kind is not known yet is in no section until the client answers; the window filters again on `ITEM_INFO_LOADED`.
- **Only items with sales** (`dealsOnlyWithSales`): keeps the rows whose destination house sells units (`salesPerDay` above 0). The
  preference is set in the configuration window; the window only reads it. It is not a control of the window.

## The window

- A standalone window (`AgioDealsFrame`), built on the shell engine (`Theme.Window.Create`, key `deals`) and titled
  "Deals". It opens at 940 × 560 and resizes between 780 × 460 and 1400 × 900 (`Theme.Window.SIZES.deals`); its position
  and size are saved in `windowLayout.deals`.
- **Sections:** the three sections are the shell navigation, in this order: `Componentes`, `Equipamiento` and `Otros`. The
  navigation follows the window navigation setting (tabs by default; side bar or icon bar). The icon bar's short labels are
  `Comp.`, `Equipo` and `Otros`, and the full name is its tooltip. Each section shows the count of its rows in the navigation.
- **Route:** the route is the minimal picker in the subtitle, as the period of Accounting. It reads as underlined text with a
  chevron, followed by the count: `<route> · N objetos`, always plural (`· 1 objetos` for one row). Its tooltip is "Cambiar la ruta"; its menu has
  the header "Ruta" and one entry per direction that is on. Choosing a route rebuilds the rows and the counts at once. There is no
  route control in the title bar.
- **On open** the window shows the direction from `dealsOpenDirection` (a direction that is off reads as the first one on), the
  section from `dealsOpenKind` (default `Otros`) and the sales filter from `dealsOnlyWithSales`. It then builds the rows.
- **Live preferences:** while the window is open, a change of the directions updates the route picker (a direction that is
  switched off is replaced by the first one on) and a change of the sales filter applies at once. A change of the opening
  direction or section applies at the next open.
- **Title bar:** the SYNC badge only (accent while Agio Sync runs, warning when it is stopped), at the right, left of the close
  button. The ignore icon is not in the title bar: it sits in the list header, and it is the toggle of the ignored view (see
  "Ignored items"); its tooltip is "Ignorados" (en: "Ignored"), without a number.
- **Search:** one search box over the list, above the rows: it matches the item names through `Agio.ItemMatch` wide match, and `;` or `,` separates
  several searches. At its right, 6 px away and vertically centred on it, is the refresh icon of the open house (see "Refresh of
  the open house"). The search box takes the rest of the row.
- **Columns:** the item (its icon and name; the name is fixed and first), then the shown columns of the `deals` grid in their saved
  order (`dealsColumns`, `dealsColumnOrder`): `Buy`, `Sell`, `Net`, `Profit`, `Margin`, `Sales` and `Age`. Column widths are computed by
  the addon; a player cannot resize a column. The column chooser is the Columns section of the Deals page of the configuration window.
  When the list is too narrow for every fixed column, the window hides `Age` first (header `VISTO`, en: `SEEN`), then `Sales`
  (header `VENTAS`, en: `SALES`), keeping at least 60 px for the name (`FIT_DROP_ORDER`, `LayoutColumns`). This is layout only:
  the saved choice of columns does not change, and the columns come back when the window is wider.
- **Sorting:** the default is profit, descending. A header click sorts by that column; a second click reverses it. The sort is a
  session state and returns to the default when the window closes.
- **Age text:** `now` when the age is under one minute; `%d min` (for example `35 min`) under one hour; `%d hrs` (for example `2 hrs`)
  under one day; `%d d` from one day on. The age is measured from the price's own time, not from the window.
- **Warnings** (one line under the search box, shown only while Agio Sync is present, `Model.SyncPresent`):
  - the sync is stopped: `Agio Sync está detenido. Últimos datos de hace <age>.` (en: `Agio Sync is stopped. Latest data: <age>
    old.`), or `Agio Sync está detenido.` when the age is unknown;
  - the house data is more than one day old: `Los datos de las casas tienen más de 1 día.` (en: `The house data is more than 1
    day old.`).
  - Without Agio Sync there is no warning. A direction without prices shows the empty state described under "Prices and houses".
- **Footer status** (the shell's status line): the route alone (`<route>`, for example `Blackwater → Horde`), live; `Actualizando
  precios: i/n` while a price refresh runs. The footer does not show the ignored count.
- **Deposit note:** "The deposit is not included in the profit." under the list. The empty state says "No hay objetos con ganancia
  en esta dirección." (en: "No profitable items in this direction.").
- **Ignored items.** Each row has an ignore icon (`Ignorar`, en: "Ignore"). Ignoring hides the item from the Deals lists
  (`Agio.Deals.Hidden`). The ignore icon in the title bar switches the ignored view on and off: in that view the rows are the
  ignored items, each row shows a `Restaurar` (en: "Restore") button instead of its ignore icon, and one click restores that
  item only. The view is session state and is off each time the window opens. Its empty state is "No hay objetos ignorados."
  (en: "No ignored items.").
- **Selection and click:** the first click on a row selects it (its aside shows the detail). A second click on the selected row loads
  the item in the Auction House window when `Agio_AH` is open (`Agio.UI.AHFrame.ShowBuyItem`); otherwise a toast asks the player to
  open the Auction House. The window never buys. A new route clears the selection; a filter that hides the row leaves the aside empty.
- **Aside** (the shell's side panel): without a selection it says "Elige un objeto para ver su detalle"; with one it shows the item
  (icon and name), the profit (`GANANCIA`, signed) with the margin and the sales per day (`sin ventas` when unknown), a slow-seller
  line ("Lento: vende menos de una unidad al día" / "Slow: sells less than one unit a day") when `PriceEngine.IsSlowSeller(salesPerDay)`
  is true (never in the table rows, and nothing when sales data is missing, #216), a chart of the
  lowest published price over the last 7 days (`GetSeries`, the price engine's real series), the buy price in the source house with
  its age, the sell price in the destination house with its age (the sell line says whether it is the lowest or the typical price),
  the net after the house cut (`Money.CutPctFor`), the estimated deposit line (`Depósito (8 h)` / `Deposit (8 h)`) for the
  destination house reusing Sell's deposit rule (`Agio.AH.Post.CalculateDeposit`, #259) only when the destination house is the
  open Auction House (the client calculates deposits for the open house only), without changing the profit or the order
  (`sin dato` / `no data` otherwise, #215), the age of the older price (`Dato antiguo` in warning when the quote is stale), and
  the lowest price of each house (`GetHousePrices`, `Sin precio` when a house has none). Its buttons: "Buscar en la Subasta" (the
  same as a second click on the row) and "Ignorar" (the same as the row's icon; the selection clears). Nothing in the aside is
  estimated: every value is a price or a count the addon holds.
- **Tooltip:** the item tooltip (`Kit.ShowItemTooltip`) plus one line that says where the sell price comes from: the lowest listed
  price or the typical price (no active listings).
- **Refresh of the open house** (owner decision, 2026-12-29, which replaces the whole-route rule of #80):
  - **Place and look.** A refresh icon (the Buy list's refresh: 28 px, glyph 14 px, rest alpha 0.75) sits at the right of the
    search box, 6 px away and vertically centred on it. It is always shown, in the three sections.
  - **When it can run.** Its tooltip is "Actualizar los precios de esta lista en la casa de subastas abierta" (en: "Refresh this
    list's prices from the open Auction House"). A second click while the run goes on stops it, and the icon shows the busy look.
  - **When it cannot run,** it is dimmed and its tooltip gives the reason. A click then shows the reason as a toast:
    - no Auction House open: "Abre la Casa de Subastas para actualizar sus precios." (en: "Open the Auction House to refresh its
      prices.") (`refresh_no_ah`);
    - `Agio_AH` not loaded: "El refresco necesita Agio Subasta cargado." (en: "The refresh needs Agio Auction House loaded.")
      (`refresh_unavailable`);
    - the open house is neither the source nor the destination of the route: "Esta ruta no usa la casa de subastas abierta."
      (en: "This route does not use the open Auction House.") (`refresh_route_closed`). Nothing else reads the open house, so
      the refresh would not change any row;
    - the list on screen is empty: "No hay objetos en la lista para actualizar." (en: "There are no items in the list to refresh.")
      (`refresh_no_items`).
  - **What it asks for.** The items of the list on screen: the rows of the current section, with the current search, the sales
    filter and the ignored view (`S.filteredRows`), in their order, with no cap. The list is taken once, at the start: rows that
    change, leave or are ignored during the run do not cut it. A run of 120 rows asks 50, 50 and 20 items.
  - **How it asks.** A `PriceRefresh` run (owner `deals`), in batches of 50 through the auction gate, for the open house only.
    The answer of each batch is a browse answer: it writes the prices into `HouseLatest` for the open house (through the Buy
    list's browse path, which the window does not repeat), and `HOUSE_PRICES_UPDATED` recomputes the rows. A Full Scan, the
    Sniper or another price refresh makes it wait or refuses it. The button never starts, needs or asks for a Full Scan
    (owner decision, 2026-12-25). It never scans automatically and never blocks a purchase.
  - **Rows and ages follow live.** A price read by the refresh is stored with the time of its answer, and the rows follow it through
    `HOUSE_PRICES_UPDATED`. The age of a row is the older of its two prices' ages (see "Age"): a row reads "now" once both of its
    prices were read now. A row whose other price was not read keeps that price's age.
  - The state follows the window's filters, the route, the Auction House (open and close, `AH_HOUSE_CHANGED`) and the run.
- **Live updates:** `HOUSE_PRICES_UPDATED` updates the rows the window shows. The window decides which keys to recompute (`Model.UpdateKeys`).
- **Escape:** the window is registered for Escape through `Theme.Window.RegisterEscClose` (the same deferred path as the Mail
  window): inside combat the registration waits for `PLAYER_REGEN_ENABLED`. The shell does not register it by itself (`escape = false`).
- **Theme:** the window is built on the theme engine (`Theme.Window`, `Theme.Nav`, `Theme.Choice`, `Theme.Button`, `Theme.Fields`, `Theme.Text`). Its colours follow
  the active skin and accent.

## Logs

Module `deals` through `Agio.Log`:

- `window.shown` (info: direction, section, sales filter), `window.section` (debug: the section chosen), `window.selected`
  (debug: a row selected or cleared, no item id), `window.ignored_view` (debug: the ignored view switched);
- `rows.built` (info, at the end of a build), `rows.cancelled` (debug), `rows.build_failed` (error, with the rows built so far);
- `refresh.started` (info: house, items, started or waiting) and `refresh.stopped` (info: its reason);
- `config.direction_refused` (warn) when a write would turn off the last direction.

Logs carry item ids and counts, never names.

## Tests

- `tests/deals_model.lua`: the rules (rows, the sell source, the cut, the 10-hour rule, the directions, the filters, the sort).
- `tests/deals_window.lua`: the window: the three sections as the shell navigation, the size (940 × 560, the bounds of
  `Theme.Window.SIZES`), the route picker in the subtitle (its tooltip, its menu with the header "Ruta", only the routes on, a
  route chosen in the menu rebuilds the rows and the count), the count text (always plural), the on-open preferences, the live
  updates, the sales filter, the age text, the arrow texture, the rows with prices at most 10 hours old, and the refresh button
  (beside the search box, always shown, dimmed with its reason when it cannot run, its tooltip per state, the list on screen
  only in every section, the snapshot taken at the start, the second click that stops it, and the footer status with the progress
  while it runs), the footer status as the route alone, the first click that selects a row and the second
  that opens it, the aside (its empty state, its detail, its search and ignore buttons), and the ESC registration in combat.
- `tests/latest_prices_after_close.lua` (in `tests/run.lua` with the price tests): every source of an open-house price (browse,
  item search, commodity search, refresh run, My Auctions, Sniper, Full Scan) read at T, then the house closed: the reading beats an
  older Agio Sync row and loses to a newer one, in GetPrice, GetReference, GetHouseQuote and GetHousePrices; plus the neutral house,
  the empty answers, the item named by the answer, and a save and load of the store.
- `tests/deals_config_page.lua`: the Deals page of the configuration window (the direction switches, the last-direction rule,
  the open options, the sales filter).
- `tests/grid_columns.lua`: the column chooser and the order shared with the other grids.
