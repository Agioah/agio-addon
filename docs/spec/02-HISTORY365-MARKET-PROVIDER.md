# 02 - Price History, Houses and the Price Engine

## Principle: real data only

Every price value in Agio is real or absent (nil). Nothing is estimated, averaged or derived from other fields.
A value comes from exactly one of these sources:

- **Local scan**: the full scan of the Auction House (`Agio/Data/AuctionScanner.lua`). It records, per item, the lowest
  unit price of the scan, the units and the listings. It never records a market value.
- **Last known price of another house**: the readings the player made while the neutral house was open
  (`Agio/Core/HouseLatest.lua`). See "Auction House prices by house" below.
- **External provider**: the files that the Agio Sync app writes into the addon folders (see "Where the Agio Sync tables
  are" below), read only through `Agio/Adapters/MarketProviderAdapter.lua`. Agio Sync always wins for an item it has a
  price for, unless a newer website download answers the house (see "Which source answers a house"). When it has none, the adapter falls back to the data of another desktop app and then to that
  app's price API (see "Desktop-app data (fallback)" below). Without any of them, the engine still works from
  local scans and stored history.

## Where the Agio Sync tables are

The Agio Sync app writes each file into the addon folder that owns it. Every addon has its own namespace in the client, so
each folder hands its tables to the core through a registry:

| Folder                            | Files                                                                  | When it is loaded                      |
| --------------------------------- | ---------------------------------------------------------------------- | -------------------------------------- |
| `Agio_Prices` (depends on `Agio`) | `pricebook_active.lua`, `pricebook_status.lua`, `pricebook_extras.lua` | with the core, every session           |
| `Agio_History`                    | `pricebook_history.lua`                                                | on first AH or Browse open, then on demand (`Agio.HistoryStore.Ensure`) |
| `Agio_Houses`                     | `pricebook_houses.lua`                                                 | on demand, see "Houses on demand"      |
| `Agio_Realms`                     | `pricebook_realm_1.lua`..`pricebook_realm_3.lua`                       | on demand, see "Other realms on demand"|

- Each folder has a publish file that runs after its Sync files in its TOC (`Agio_Prices/Publish.lua`,
  `Agio_Houses/Publish.lua`, `Agio_History/PricebookPublish.lua`, `Agio_Realms/Publish.lua`). It hands the tables of its own
  namespace to `Agio.SavedPrices.Offer(folder, ns, fields)`, which publishes them at the `ADDON_LOADED` of the folder, when the
  saved copy is there to compare with (see "Saved copy of the Agio Sync tables" below). Only tables are published.
- `Agio/Core/Pricebook.lua` is the registry. `Agio.Pricebook.Get(kind)` returns the published table, or nil while its addon is
  not loaded. The kinds are `active`, `status`, `extras`, `history`, `houses` and `realms`. `Set` logs `pricebook.published` (the
  kind and, for the item tables, the row count) and fires `PRICEBOOK_PUBLISHED` with `{ kind }`; the market provider drops
  its derived caches of the active pricebook on it.
- The market provider reads every table through the registry first. The namespace field of the same name (`ns.PricebookData`
  and the others) is only the fallback for the offline tests, which load the files into one namespace.
- The deploy keeps the real Sync files of every module folder (`scripts/deploy.ps1`): a placeholder never replaces one.

### Packed rows (Agio Sync contract)

The item rows of the active pricebook (`items` of `ns.PricebookData`, file `Agio_Prices/pricebook_active.lua`) and the
rows of each house of the houses file (`ns.PricebookHouses`, file `Agio_Houses/pricebook_houses.lua`, each house with
`columns` and `data`) come in one of two forms. The reader decides per row, by its type:

- **A table**, the values in the order of the table's `columns`: `{ 12345, 13000, nil, 0.5, 490123 }`. Older Agio Sync
  versions write this form.
- **A packed string**, the same values joined by `,` in the order of `columns`, with an empty field for a missing
  (nil or null) value: `"12345,13000,,0.5,490123"`. Numbers are written as numbers (`3.25`). A field that is not a number
  stays a string. A row may end before the last column: the missing fields are nil. The table that holds the rows carries
  `packed = true`.

`Agio/Core/PackedRow.lua` reads the form:

- `Decode(row, ncols)` gives the table row of a row (a table is returned as it is; an empty field is nil).
- `Field(row, pos)` reads one field by its position, with no table built. The scan of every row for the newest hour uses it.
- `Cached(row, ncols)` keeps decoded rows, up to 2,000 per column count in two generations, so a tooltip or a refresh that
  reads the same item decodes it once. The cache is cleared at each publish of an Agio Sync table (`PRICEBOOK_PUBLISHED`).

These two forms are the raw rows. The market provider does not call these functions itself: it reads every table through
`Agio.PriceRows`, which uses them for the raw rows and knows the compact form (see "Compact form of the prices" below). The website
download keeps this packed form and is read with `Agio.PackedRow`.

## Saved copy of the Agio Sync tables (`Agio.SavedPrices`)

CurseForge replaces the folders of the package, so an addon update leaves the files of Agio Sync empty until its next sync. The
saved variables survive. `Agio/Core/SavedPrices.lua` keeps a copy of each table there, and everything about it is in that file.

| Kind                         | Saved global      | Saved file (addon)   |
| ---------------------------- | ----------------- | -------------------- |
| `active`, `status`, `extras` | `AgioPricesCopy`  | `Agio_Prices`        |
| `houses`                     | `AgioHousesCopy`  | `Agio_Houses`        |
| `realms`                     | `AgioRealmsCopy`  | `Agio_Realms`        |
| `history`                    | `AgioHistoryCopy` | `Agio_HistoryCopy`   |

- **The player's own data is never in the same file.** A saved file is one Lua chunk: when it does not load, the client drops all of
  it. So no copy goes in the saved file of `Agio`, `Agio_History`, `Agio_Farm` or `Agio_Accounting`. `Agio_HistoryCopy` is a
  load-on-demand addon of the package that exists only to own the saved file of the history copy; it has no data and no behaviour.
- **When.** Each kind is settled once, when its folder has loaded: at its `ADDON_LOADED`, or right after the load on demand that
  asked for it, whichever comes first. The houses, the history and the realms read their copy only when they load today. A session
  that does not load them does not touch their saved file. `Agio_HistoryCopy` is loaded by the settle of the history, and it makes no
  difference which of the two addons loads first.
- **Which one is published.** The file and the copy are compared by the date the table already carries: `as_of_date` for the
  prices, the houses and the history, the last check (else the last sync) for the status, `updated_at` for the extras.
  1. A table with data beats one that is missing, empty or broken.
  2. The newest wins. The same date, or a date that cannot be compared, means the file.
  3. A file and a copy of another series (region, ruleset and faction; region and ruleset for the houses) are not compared: the
     file with data wins. A copy dated more than one day ahead of the clock never beats a file with data.
  4. The houses are compared house by house, so the published book may take one house from each. A house or a history that the
     price download preference turns off is not taken from the copy.
- The published table keeps its own dates, so the player sees the real age of the prices. A copy gets the same checks as a file: one
  of another region or ruleset is never read (see "Other realms on demand").
- **The state of the Agio Sync app** is not known from a copy: a saved `running` is read as no state, so no text says that the app is
  open. The date of the last sync is the saved one.
- **One table in memory.** The saved global points to the published table, and the loser is released at once (a raw file of the same day
  after the comparison of "Compact form of the prices"). No reader writes in a published table.
- **What is not saved.** Before a table goes in the saved global, its constants are counted (each key, string and number). Lua 5.1
  allows 2^18 in one chunk; the tables of one saved file may use 250,000 together. A table over it, or with a value that the
  client cannot write back (a function, an infinite number), is published and not saved, with a warning. A table is saved whole or not at all.
- `SavedPrices.KEEP_HISTORY` turns the history copy on. With `false`, `Agio_HistoryCopy` is never loaded and the history works as
  it did without a copy; the folder can then leave the package.
- An error while settling is logged, the file is published as it came, and the saved copy is left alone.
- The update that brings the copy still empties the prices once: there is no copy yet.

### The copy of the other realms

- The copy keeps **the realm in use only**: the one of the character that made `Agio_Realms` load. The client writes a saved file from
  memory, so keeping the realms not in use would keep them in memory until the logout (about 4.5 MB each for three houses, in the compact form). The realms left out
  are logged (`pricebook.copy.left_out`, with their region and ruleset). They are still in the files, but after an addon update
  they have no prices until the next sync.
- The copy of one realm is replaced only by the data of another realm that the player really uses. A session on the realm of the
  current files does not load `Agio_Realms` and leaves the saved file as it is. A character on a realm with no data in the file or in the
  copy leaves the copy of the other realm in place, in the compact form (at most about 4.5 MB for three houses).
- `SavedPrices.KEEP_OTHER_REALMS` (`false`) makes the copy keep every realm.

### Logs of the copy

`pricebook.published` carries the kind, the rows, the origin (`file`, `copy` or `mixed`), the date and the duration.
`pricebook.copy.refused` (kind and reason) says why a copy was not used, `pricebook.copy.not_saved` why a table was not saved, and
`pricebook.copy.left_out` which realms were left out. `pricebook.rows.refused` names compact rows that are broken or of an unknown form, `pricebook.pack.refused` a
table that stays raw and why, `pricebook.pack.rows` each table that was packed or found equal to the copy, and `pricebook.pack.done` the time of a folder: the
total, the frames and the longest frame.

## Compact form of the prices (`Agio.PriceRows`)

The rows of a house and the history exist in two forms. The **raw** form is the one Agio Sync has always written (one text or table per
item). The **compact** form takes about a fifth of the memory. `Agio/Core/PriceRows.lua` is the only file of the addon that knows
the compact form; every reader asks it for a row, a field, the list of items, the count or the points of an item, and gets the same answer
from both forms. Its callers are the market provider (the row of an item, the units sold, the newest hour, the item lists, the history of an
item), the pricebook registry (the counts) and `Agio.SavedPrices` (the checks, the packing and the comparison).

- **Reading.** A row is found by a search of its block, then of its key in the block. Three bounded caches keep it as fast as the raw form: the
  decoded rows (2,000 in two generations), the decoded headers of the blocks (256 in two generations, about 1 KB each) and the place of
  the last row, for the scans in the order of the ids. A publish empties them.
- **Three inputs, one answer.** The addon accepts the raw files, the compact files and its saved copy. Compact rows are used as they
  are. Raw rows are packed by the addon.
- **Raw files stay supported at least until 1.0.0** (owner decision, 2027-01-02). A player may never update Agio Sync, so everything here works with
  raw files only, in both raw forms (table rows and packed strings): the prices, the other houses, the history, the realm files, and the saved copy made from them.
- **Packing in the background.** It runs in `Agio.FrameJobs`, in steps of about 3 ms per frame, and stops in combat. Until it ends, the readers use the raw rows.
  The change is one assignment (`items.data`, `data` of a house, or `items` of the history), so no reader sees half of it.
- **The saved copy** is written with the packed table when the packing of its folder has ended. A logout or a reload before that
  keeps the copy of before, whole.
- **A raw file of the same day as the copy.** The date is only a day, and Agio Sync may write several times in one, so the date does not
  prove that both are the same data. The rows are compared one by one in the same steps: when all are equal the raw rows are released and the
  copy is used, with no packing; at the first difference the file is packed.
- **What does not fit** (see "Limits" below) stays raw, with a warning in the log (`pricebook.pack.refused`). Never a rounded value.
- **Broken or unknown compact rows**, in a file or in the copy, are refused as a whole with a log, and the other source is used.

### Compact format 1: the contract with Agio Sync

This section is enough to write the files. `tests/fixtures/compact_format.json` has inputs with their exact output, and
`tests/fixtures/compact/` a small example of each file. The same input always gives the same bytes. The format changes only together
with its number: `compact` in the files, `packed_format` in `Agio/manifest.json`.

**When.** `Agio/manifest.json` has `"packed_format": 1` when the addon reads this format. Without the field, or with a number that
Agio Sync does not know, Agio Sync writes the raw files. The folders, the file names and the `addon_format` of the status do not change.

**Files.** Each file is the present one with one table replaced:

| File                     | Replaced table                   | By         |
| ------------------------ | -------------------------------- | ---------- |
| `pricebook_active.lua`   | `items.data`                     | price rows |
| `pricebook_houses.lua`   | `houses.<house>.data`, each one  | price rows |
| `pricebook_realm_N.lua`  | `houses.<house>.data`, each one  | price rows |
| `pricebook_history.lua`  | `items`                          | history    |

Every other field stays as it is, `columns` and `no_value` included; `packed = true` is left out. A house with a value that does
not fit is written raw, whole; the forms can be mixed in one file, house by house. The status and the extras have no compact form.

```lua
data = {
  compact = 1,
  count = 3,      -- all the rows, those of `base` and those of `variants`
  columns = 8,    -- how many columns each row has: the length of the `columns` list of the table
  base = { first = { 765 }, blocks = {
    "...",
  } },
  variants = { first = { 21092120539 }, blocks = {
    "...",
  } },
},
```

```lua
items = {
  compact = 1,
  count = 2,
  points = {
    [765] = "...",
    [774] = "...",
  },
},
```

Lua accepts any white space between the parts. Write one block or one item per line: a table constructor has no limit of items, a text
has no limit of length, and one file stays far below the 2^18 constants that Lua 5.1 allows in one function. A section without rows
has two empty tables.

**Digits.** A digit is one character. There are 90, with the values 0 to 89, in this order: the ASCII characters from `!` (33) to `~` (126)
without `"` (34), `\` (92), `` ` `` (96) and `|` (124). So `!` is 0, `#` is 1, `[` is 57, `]` is 58 and `~` is 89. No digit needs an escape in a Lua text
between double quotes. A number "in *w* digits" is written in base 90, the most significant digit first, filled with `!` on the left; in 0 digits it is
the empty text.

**Rows and keys.** `base` has the rows of an item (key `765`), `variants` those of an item with a suffix (key `765:1204`). Each
section is sorted, by id and then by suffix as a signed number, and cut in blocks of 64 rows; only the last block may have fewer. `first`
has one whole number per block, the key of its first row: the id in `base`; `id * 2097152 + suffix + 1048576` in `variants`.

**Block.** One text, the parts one after the other with nothing between them:

1. The number of rows, in 2 digits.
2. The length in characters of all the headers together, in 2 digits.
3. The headers: the key columns first (the id; in `variants` the id and then the suffix), then the value columns in the order of `columns`.
4. The keys, row by row: the id, followed in `variants` by the suffix, each in the width of its header.
5. The values, column by column: for each column, the value of every row in the width of its header.

**Column.** Each column of a block is written on its own, the key columns with the same rules:

1. *Decimals* `d`: the most decimals that a value of the column needs in this block, without the zeros at its end (`3.50` needs 1), from 0 to 6. Every
   value is multiplied by `10^d`, which gives a whole number.
2. *Base*: the smallest of those whole numbers.
3. *Written value*: `whole number - base + 1`. A missing value is 0.
4. *Width*: 0 when no value is missing and all are equal, else the digits that the largest written value (`largest - base + 1`) needs. With width 0
   nothing is written for the rows.
5. *Header*: the width (1 digit), the number of digits of the base (1 digit), the form (1 digit), and the base without its sign. The form is `d`,
   or `d + 7` when the base is negative. The base has as many digits as it needs, and at least 1.
6. A column without any value in the block has the header `!!!` and nothing else.

**Values.** An empty field, a `null` and a field that the row does not have are all a missing value. `0` is a value and is written as such.
A row may have more fields than columns: they are left out.

**Limits.** These rows do not fit, and their house is written raw: a key that is not `id` or `id:suffix` in plain decimal digits; an id outside 1 to 40,000,000;
a suffix outside -1,048,575 to 1,048,575; a field that is not a number; a number with more than 6 decimals; a column where a whole number (step 1)
or a written value (step 3) is 90^8 (4,304,672,100,000,000) or more, without its sign; no columns, or more than 40.

**History.** The text of an item has its hourly points and then its daily points. The input is the present text, `<hourly>|<daily>`, with points
`key,lowest,typical,listings`.

1. *Points.* A point without exactly four fields or without a key is left out. A `lowest` or a `typical` that is not above 0 is a missing value;
   a `listings` of 0 is a value. A point with the three missing is left out. The points of a list go by ascending key; Agio Sync never
   writes a key twice in a list.
2. *Free number.* A whole number from 0 up is written with the least significant part first, in base 45: while it is 45 or more, write the digit
   `45 + (number modulo 45)` and divide it by 45 without the rest; then write the digit that is left (0 to 44).
3. *Signed number.* `v` is the free number `2 * v` when it is 0 or more, and `-2 * v - 1` when it is negative.
4. *List.* The number of points as a free number, then each point:
   - the free number `(key - key of the point before) * 8 + flags`, with the flags 1 (no `lowest`), 2 (no `typical`) and 4 (no `listings`) added up;
   - for `lowest`, `typical` and `listings`, in this order and only when it has a value, the signed number of its difference with the last
     value of the same field in the list.
   The key and the last values start at 0 in each list.
5. An item whose text has no `|` is the empty text `""`. An item without points is `!!` (two empty lists).
6. *Limits.* A key below 0, or a key or a value that is not a whole number or is 100,000,000,000,000 (10^14) or more without its sign, does not fit: the
   whole history is written raw.

## Which source answers a house

Three sources can hold the prices of a house of the player's region and ruleset: the Agio Sync file, its saved copy and the website
download (`Agio.WebPrices`). They compete with one rule, and one source answers each house (owner decision, 2026-12-31).

- **The newest wins.** At the same date the order is: Agio Sync file, saved copy, website download.
- **Same unit.** Two sources are compared by the UTC hour of their newest row when both have one; otherwise by the UTC day of both. So a
  day without an hour never wins or loses against an hour of the same day: the order decides. A source without any date keeps its place
  in the order.
- **One place.** The file and the copy are compared when the table is published (see above). The market provider then compares the
  result with the website download (`WebAnswers`, `OwnWebHouse` for the own house and `HistorySource` for the history) once per publish or resolved realm, not at each
  price read. Every reader asks there: the prices, the units sold per day, the item lists, the dates, the statistics and the source.
- **No mix.** An item that the winner does not have is not looked up in the losers. Another desktop app's data stays the fallback
  for an item without a price.
- **Exact variant reads (`exact = true`).** `PriceEngine.GetReference(itemKey, { exact = true })` (propagated through `GetPrice`,
  `MarketProvider.GetItemPrices`, `GetHouseItemPrices` and `WebPrices.ReadItem`) answers only with the price of that exact
  random-suffix variant (`i:<id>:<suffix>` or `i:<id>:-<suffix>`), or `nil`. It skips blended plain-item fallbacks, history
  (keyed by bare item id), imports and desktop-app fallbacks. General reads (without `exact`) keep the blended fallback for
  variants without their own row. For an item without a suffix, `exact` changes nothing. Disenchant uses `exact = true` so an
  unpriced or valuable variant is never mistaken for the plain item.
- **History.** It has its own winner by the same rule: the date of the history file (`as_of_date`) against the hour of the website
  file. A source without history does not compete, so the winner of the prices never hides the history of another one.
- **The player's own readings** keep the place they have over all of them (see "Prices").
- The source label is that of the winner. A copy is Agio Sync data and has its label. Agio never changes, empties or copies the
  website files.
- Each choice between two sources is logged (`provider.source.chosen`, with the house and both dates).

## Website price files (`Agio.WebPrices`)

A player without Agio Sync can download price files from the website into the optional folder `Agio_WebPrices` (not in this
repository and not in the release ZIP). Its TOC (`Agio_WebPrices.toc`) depends on `Agio` and lists a fixed set of all possible
house files (`<region>-<ruleset>-<faction>.lua`); files listed in the TOC that are missing on disk are normal and ignored by the
client, since the player copies only their own downloaded house files (normally their own faction house and the neutral house).
Each present file calls `Agio.WebPrices.Add(tbl)` once per house before login.

- **Format.** Each table uses `schema = "agio.web_prices"`, `schema_version = 1`, `region`, `ruleset`, `faction`, `as_of_hour`
  (UTC unix hours), `columns`, `packed = true`, `items` (same packed row format as Agio Sync, read through `Agio.PackedRow`),
  and optional `history` (same packed string format as Agio Sync, last 30 days daily only, no hourly points).
- **Validation.** A broken table or a newer `schema_version` is ignored with one warning log and one short notice per session.
- **Scope filtering.** Accepted tables wait in memory until the player's region, ruleset and faction are known; then only the
  houses of the player's region and ruleset are kept and the others are dropped. If valid files were loaded but none match the
  player's region and ruleset, one short notice per session names `agioah.com`.
- **Storage and decoding.** Nothing is written to `SavedVariables` and nothing is decoded until an item, house or history
  series is read.
- **Precedence.**
  1. **Agio Sync, its saved copy and the website price files** compete house by house, and the newest answers (see "Which
     source answers a house" above).
  2. **Another desktop app's data** remains the fallback when the source of the house has no price for the item.
  3. **Player's own scan vs. web file:** per item, the newest of the own scan and the web file wins (`asOfHour` / `asOfDay`);
     two sources are never mixed in one item.
  4. Without `Agio_WebPrices`, nothing changes.
- **Age, freshness and label.** Web file rows carry `asOfHour` (from the row or the file's `as_of_hour`) and `asOfDay`, so age
  and freshness behave like any other price. Source label: es `"Descarga web"`, en `"Web download"`.
- **Deals.** With own + neutral web files and no Agio Sync, `Agio_Deals` runs normally and reports without error that the other
  faction has no data.

## Desktop-app data (fallback)

The fallback is read by `MarketProviderAdapter.lua` and only for an item that Agio Sync does not price. It never replaces an
Agio Sync price (see "Which row answers an item" below).

- **Where it comes from.** The app's data file is read through the global load function that it
  calls: Agio wraps the handler that was there before and forwards every call to it. A call is one block
  (a tag, a scope and the block's text). The blocks arrive before the login and are kept unparsed until the character's house
  is known (after the login, when the scopes are resolved). Then the blocks of this character's house and region are parsed
  at the first read. The other faction's house of the same ruleset is kept and parsed the first time that house is read.
- **Which blocks count.** The blocks of the character's house, whose scope is `<ruleset>-<faction>` (for example
  `Normal-Horde`): the item prices (`AUCTIONDB_NON_COMMODITY_DATA`), the scan statistics (`AUCTIONDB_NON_COMMODITY_SCAN_STAT`)
  and the historical averages (`AUCTIONDB_NON_COMMODITY_HISTORICAL`). Of the region (scope `Forever-<region>`, for example
  `Forever-US`) only the units sold are read (`AUCTIONDB_REGION_SALE`). A region block never gives the price of a house, nor its
  date: the region's commodity prices and averages are not kept (#230). The file has no neutral house.
- **Fields.** `minBuyout` is the lowest, `marketValue` the typical (`marketValueRecent` when the file has no market value),
  `historical` the longTerm, `numAuctions` the listings. `regionSoldPerDay` is the units sold per day, stored by the app
  times 1000: the file route divides it by 1000. A value of 0 or less is no value. A row whose item is not a plain item id (an
  item level such as `i:<id>::i<level>`, or a variant such as `p:<id>:...`) is another item and is not read.
- **Date.** Each block has the time it was downloaded (`downloadTime`, unix seconds). Every row read from these blocks is dated
  with the download time of the character's house (`GetExternalDownloadTime`): the newest `downloadTime` among the blocks of
  that house. `asOfHour` is that time in UTC hours and `asOfDay` the UTC day. So the rows of one house share one date.
- **Limit.** Rows with no date, or older than 14 whole days, give no price (#230). The same limit applies to the other
  faction's house. Such a house has no desktop-app data (`HasExternalHouse`). The units sold are no price: they have no limit.
- **Price API.** The prices of the app's addon never enter here: they come only through `Agio.Imports` (see "Prices of other
  auction addons"). The adapter asks the API only for the units sold per day (`DBRegionSoldPerDay`, never divided), when neither
  Agio Sync nor the file has them. It runs only while that addon is loaded or when a price API that is not Agio's own
  compatibility surface exists.

### Which row answers an item

- A row of Agio Sync with a price (`lowest`, `typical` or `longTerm`) wins as a whole. No price of two sources is mixed in one
  item.
- Otherwise a desktop-app row with a price gives the prices, the dates and the listings, with `fromApp = true`. The Agio Sync
  row's `salesPerDay` is kept when it has one (demand is not a price). The Agio Sync row is never changed.
- Otherwise the Agio Sync row is returned when it has a `salesPerDay`, and the desktop-app row (demand only, or nothing) when
  it does not.
- The own house of the houses readers (`GetHouseItemPrices`) follows the same rule. When no desktop-app row has a price, it
  also keeps an Agio Sync row that has only listings or only `salesPerDay`.

### Age of a desktop-app row

- A desktop-app row with a price always has a date and is aged by it: `asOfHour` when it has one, else `asOfDay`. Its age is the `typicalAgeDays`
  and the `lowestAgeDays` of an item that comes from it, and the 3-day freshness rule of `GetPrice` applies to it, even when Agio
  Sync is present. The age of Agio Sync is not used for such an item.

## Houses on demand and the own house from the active pricebook

- **The own house** is the faction of the active pricebook (its header, `series.faction`). Its figures are the active
  pricebook row of the item, in the shape of a house row (`GetHouseStats`, `GetHouseItemIds`, `GetHouseAsOfDay` and
  `GetHouseAsOfHour` answer it from the active pricebook). This is what the tooltips read, and it needs no houses file.
  The houses file is read for the own house only when it is loaded and the active pricebook has no figure for the item
  (an older Agio Sync that still writes that block there). The own house never loads `Agio_Houses`.
- **Another house** (`neutral`, or the other faction) reads `Agio_Houses` on demand. The first read that needs it loads
  the addon once per session (`Agio.AddonsAdapter.Load("Agio_Houses")`); the load is logged as `pricebook.houses.load` with
  its duration. A failed load is one warn (`pricebook.houses.load.failed`) and is not retried until the next reload.
- **Preload.** Ten seconds after the player enters the world, `Agio_Houses` is loaded when `Agio_Deals` is installed and
  enabled, the addon that reads the prices of the other houses. Otherwise the preload is skipped (`pricebook.houses.preload.skip`,
  debug).
- **Tooltips never load a history or a houses addon.** The tooltip price reads the own house from the active pricebook
  (above), so it never reaches the houses file of another house. Without `Agio_History` the price engine has no
  pricebook-history fallback, and the charts show only what is loaded.
- **The price history charts** call `Agio.PriceEngine.EnsureHistory(reason)` before they read the series (the side chart of
  the Auction House does, `Agio_AH/UI/SideChartPanel.lua`).

## Other realms on demand (`Agio_Realms`)

- A realm is a region and ruleset (`us.normal`, `eu.pvp`, etc.) with three houses (`alliance`, `horde`, `neutral`).
- Agio Sync writes the current realm to `Agio_Prices/pricebook_active.lua`, `Agio_Houses/pricebook_houses.lua` and
  `Agio_History/pricebook_history.lua`, and up to 3 other realms to `Agio_Realms/pricebook_realm_1.lua`..`_3.lua`.
- The active pricebook (`pricebook_active.lua`) and the history file (`pricebook_history.lua`) are checked against the
  character's realm before use: prices or history of another realm are never shown as the character's own.
- When the character's region and ruleset are known and the active or houses file belongs to another realm,
  `MarketProviderAdapter.lua` loads `Agio_Realms` once per session (`Agio.AddonsAdapter.Load("Agio_Realms")`).
- Only the slot matching the character's region and ruleset is published; the other slots are freed. The saved copy follows the
  same rule (see "The copy of the other realms").
- When a slot matches, the character's faction block acts as the own house and the other blocks act as the other houses
  through the existing readers (`GetItemPrices`, `GetHouseItemPrices`, `GetHouseItemIds`, `GetHouseAsOfDay`,
  `GetHouseAsOfHour`, `GetAllItemKeys`, `GetStats`, `HasActivePricebook`).
- When no slot matches (or `Agio_Realms` is missing, disabled or holds placeholders only), the addon behaves as with no Sync
  data for this realm.
- For a player with one realm, `Agio_Realms` is never loaded.
- If the character's identity is known late at login, `RefreshScopes` decides again.
- Loads and misses are logged with `Agio.Log` (`pricebook.realms.load`, `pricebook.realms.no_match`,
  `pricebook.realms.load.failed`), including reason, duration, slot, region and ruleset, with no character name.

## Prices of other auction addons (`Agio_Import`)

Players who already use another auction addon have prices and a history saved. Agio reads them where it has none of its own.
Only addons with more than 100,000 downloads and a version for Forever are read.

- **Apart from the core.** The readers live in `Agio_Import`, a load-on-demand addon. The core has only `Agio.Imports`
  (`Core/Imports.lua`): the list of supported addons, the detection and the registry of readers.
- **Detection.** Once the character is known, the core checks whether a supported addon is installed and enabled. With at
  least one, it loads `Agio_Import` by itself, once per session. With none, `Agio_Import` is not loaded. The player has nothing to
  turn on. Only the readers of the addons found are registered.
- **Read only, one item at a time.** A reader looks up the item it is asked for. It copies no table, keeps no saved data and
  never writes to the other addon's data. Agio's own compatibility surface of another addon is never read as that addon.
- **A reader that fails** (an error, or a saved format it does not know) is turned off for the session with one `warn` log
  record. The rest of Agio goes on without it.

| Addon (folder)            | What is read                                                                                                   | House                                       |
| ------------------------- | -------------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| AHDB (`AuctionDB`)        | lowest, median and quantity: scans of up to 7 days, then one point per day for 180 days                        | each house by its name, neutral included    |
| Auctionator (`Auctionator`) | last lowest; the lowest and the quantity of each day it keeps                                                | the player's faction only (see below)       |
| TradeSkillMaster (`TradeSkillMaster`) | lowest and market price, with the desktop-app date | own house only, through the adapter |

- **AHDB** saves `AuctionDBForeverSaved.houses["<region>-forever-<ruleset> <House>"]`. Only the house of the character's region
  and ruleset is read. A price of 0 is no price. An item with a random suffix has no imported price, because AHDB's plain item
  mixes every suffix.
- **Auctionator** saves by the player's faction even while the neutral house is open, so its price may come from the neutral
  house. It answers for the own house only, and the row is marked `houseUncertain`. Its day starts at local midnight; the
  point is dated with the UTC day of its middle.
- **TradeSkillMaster**: Agio is compatible with price sources and feeds on their prices. It does not adapt itself to any of
  them. Every source goes through the same reader interface and gives a price with its date and its house; no window, text or
  option is made for one source, and what a source offers beyond that is not read. `Agio_Import/Readers/TradeSkillMaster.lua`
  delegates to `Agio.MarketProvider` (the boundary guarded by `tests/source_guard.lua`) and returns only the own house's
  `lowest` (`DBMinBuyout`) and `median` (`DBMarket`) with the real desktop-app date (`GetExternalDownloadTime`). Undated rows
  return `nil`. This is the only way in for those prices, in `GetPrice` too (#230). Agio's own compatibility surface (`_isAgioBridge`) is never read as TradeSkillMaster. Source documentation:
  TradeSkillMaster Support Articles for `DBMinBuyout`, `DBMarket` and `GetCustomPriceValue` (see `docs/third-party-notices.md`).

### When an imported value is used

- Agio's own readings, Agio Sync, the website files and the desktop-app data always go first. An imported value only fills a
  field that none of them has: it never replaces a value and is never averaged with one.
- `lowest` takes the imported lowest and `typical` the imported median. The median is never shown as a lowest. The field's source is
  `"import"`, and `lowestFrom` or `typicalFrom` is the name of the addon.
- An imported value older than 14 days is not used. An imported lowest is not used either when a Full Scan or a search of that
  house, made after it, did not find the item.
- With two addons, the lowest and the median are each taken from the addon with the newest day; on the same day, AHDB. An addon
  with no median never hides the median of the other.
- `GetMarketValue` returns an imported median only when `GetUsualPrice` has no value of the player's own scans, so the
  Sniper keeps its reference. `HasMarketData` does not count imported prices.
- `GetMarketStock` returns the imported quantity only when the player has no quantity of their own and no complete Full Scan.
- **Charts.** The points of one addon (AHDB, else Auctionator) fill only the fields of a day, an hour or a 6-hour
  bucket that have no reading. A filled point carries `lowestFrom` or `typicalFrom` with the name of the addon.
## Single entry point: `Agio.PriceEngine`

Widgets and modules read prices only through `Agio.PriceEngine` (`Agio/Core/PriceEngine.lua`). They never call
the provider adapter, `Agio.History365.Get*` or `Agio.VendorItems` for prices. The engine is the only file that reads the
provider; its single adapter-access function is `ProviderAdapter`.

### Functions

- `GetPrice(itemKey, nowDay)`: every price field with its provenance (below).
- `GetReference(itemKey, opts) -> copper, ageDays, tag`: `typical` when it exists, else `lowest`. `tag` is
  `"typical"` or `"lowest"`, so a widget can label the fallback. `opts.nowDay`; `opts.maxAgeDays`: an older value
  is ignored and nil is returned.
- `GetListPrices(itemKey, opts) -> lowest, market`: both prices from one reading of the item, each nil when there is none, for
  the order of long lists. `opts.house` as in `GetReference`. The pricebook history is read only when one of the two is missing, and
  its points are not kept in memory.
- `GetSellValue(itemKey, opts) -> copper, channel, ageDays`: the reference on channel `"auction"` (the AH cut applies);
  otherwise the NPC sell price on channel `"npc"`; otherwise `0, nil, nil`.
- `GetCostValue(itemKey, opts) -> copper, channel, ageDays`: the cheaper of the NPC buy price (when an NPC sells the
  item) and the reference, on channel `"npc"` or `"auction"`; `0, nil, nil` when neither exists. `opts.vendorBuyFallback`
  is an extra NPC buy price (a static DB price); the lower positive price wins.
- `GetVendorInfo(itemKey) -> { sell, buy }`: NPC prices in copper (`sell` from `ItemCatalog` or `C_Item.GetItemInfo`); `0` means unknown.
- `GetDemand(itemKey) -> salesPerDay|nil, source`: `source` is `"provider"` (when the pricebook has `salesPerDay`).
- `IsSlowSeller(salesPerDay) -> boolean`: true only when `salesPerDay` is a positive number strictly below `1`
  (`PriceEngine.SLOW_SALES_PER_DAY = 1`). `nil` or `0` is unknown, never slow (#216).
- `GetBestTime(itemKey, nowDay, nowHour) -> table`: computes the cheapest and most expensive weekday and 6-hour window from
  real stored prices only (`GetSeries` for `"90D"` and `"7D"`, handling both `History365` schema 4 and `pricebook_history`
  formats). Daily points keep the weekday of their **stored UTC day key** (`1..7`, Sunday = 1) so daily comparisons never
  shift across time zones; each weekday requires at least 2 distinct dates (`BEST_TIME_MIN_WEEKDAY_DATES = 2`) before it can
  win. 6-hour buckets (`00–06`, `06–12`, `12–18`, `18–24`) use the **local clock** (`Agio.LocalTime`). Weekdays require at
  least 14 distinct days of data (`BEST_TIME_MIN_DAYS = 14`); hours require at least 3 distinct local days
  (`BEST_TIME_MIN_HOUR_DAYS = 3`). When the best and worst differ by less than 3 % of the average (`BEST_TIME_MIN_SPREAD_PCT
  = 3`), `daysFlat` or `hoursFlat` is true and no recommendation is shown. Returns `{ hasDays, daysFlat, dayCount, minDays,
  buyDay, buyDayPct, sellDay, sellDayPct, hasHours, hoursFlat, hourDayCount, minHourDays, buyBucket, buyBucketPct, sellBucket,
  sellBucketPct }` (#217).
- `GetOwnSalesPerDay(itemKey, nowSec) -> number|nil, integer`: the player's own units sold per day over the last 14 local days
  (`OWN_SALES_DAYS = 14`), reading through the lazy reader registered by `Agio_Accounting` (`RegisterOwnSalesReader`; never
  loading accounting at login or first open, #242). `AccountingLedger` has no per-sale unique id (mail deduplication happens
  upstream in `acc.soldMails`), so every `kind == "sale"` row is counted (including two real sales of the same item, amount
  and buyer in the same second). Returns `nil, count` below 3 sales (`OWN_SALES_MIN_COUNT = 3`) (#224).
- `GetHousePrices(itemKey) -> { own, open, horde, alliance, neutral }`: the price of the item in each auction house. See
  "Auction House prices by house".
- `GetHouseStats(itemKey, houseKey) -> table|nil`: the market figures of one house from the houses file.
- `GetHouseReference(itemKey, houseKey) -> copper|nil`: the reference price of one house from the houses file (`typical`, else `lowest`).
- `GetMarketValue(itemKey, opts) -> copper|nil, ageDays`: the market value only (`typical`), never the lowest. `opts.house`
  reads another house from its houses file; the own house or no house reads the faction's `GetPrice`. The Sniper's market reference
  is this value, else `GetUsualPrice` (see "Usual price per house" below).
- `GetUsualPrice(itemKey, { house }) -> copper|nil, days`: the usual price of an item in one house, the median of the lowest unit
  buyout of the days of its last 14 with a complete Full Scan of that house. `days` is how many days it takes. nil without a day.
- `GetScanDays(house) -> days`: how many of the last 14 days had a complete Full Scan of the house (0 to 14). Cheap: it reads
  one short string.
- `HasMarketData(house) -> boolean`: whether a real market source covers the house right now: the Agio Sync houses file (or its
  pricebook, for the own house) or the desktop-app data of the house. The player's own scans never count.
- `GetSeries(itemKey, range, nowDay, nowHour)`: the series of `History365` for the price charts, filled on missing
  hours/days from the published pricebook history when present. `range` is one of `1D`, `7D`, `14D`, `30D`, `60D`, `90D` (the
  year range `1A` does not exist in the price charts). `1D` and `7D` are built from the **hourly samples** by
  `Agio.PriceEngine.BuildHourlySeries` (see "Chart ranges" below); `14D` to `90D` are day-by-day from the daily record. It contains only stored
  samples: no synthetic points ("now", reference, interpolation or fill between fields); a field that was not stored is
  nil and charts show a dash, and with fewer than 2 points that carry a reading the chart shows its empty state.
- `GetAvailability() -> { provider, providerAgeDays, pricebookHistory, typical, demand, longTerm }`: which real
  sources are usable now. `provider` is true when the active pricebook has items; `pricebookHistory` is true when
  the published pricebook history holds at least one item for the active series (`region.ruleset.faction`, using Agio Sync ruleset
  codes `normal`, `pvp`, `roleplay`, `roleplay_pvp`, `hardcore`); `typical` is true when `provider` or
  `pricebookHistory` is present; `demand` and `longTerm` come from the provider only. Ages are whole days, nil when
  unknown.
- `ReferenceLabel(tag) -> string|nil`: the visible name of a `GetReference` tag (`"typical"` -> Mercado / Market,
  `"lowest"` -> Mínimo / Minimum). Widgets whose label says "market" show it only when the tag is `"typical"` (columns
  switch to "% MIN", the tooltip shows "Market —"); the Dashboard inventory value uses `GetReference` only and lists the
  unpriced items.
- `ProviderAgeDays()`: days since Agio Sync's last sync (`last_sync_unix` / `last_check_unix`, nil when unknown). A desktop-app
  row is not aged by it (see "Age of a desktop-app row").
- `VendorVsAuction(itemKey, unitPrice, qty, deposit)`: NPC sale against an auction sale after the AH cut and the deposit.

### `GetPrice` fields and provenance

- `lowest` is the newest of its candidates, each with the time of its own value. On a tie the earlier candidate of this list wins:
  1. the own house's lowest of `GetHouseQuote` (the player's last reading of the own house, else its daily record, else its
     house row), when it comes from the provider or is at most 14 days old;
  2. the provider row (Agio Sync or the desktop-app data): exact at its `asOfHour`, else at the start of its `asOfDay`, else at
     the Agio Sync sync time when an Agio Sync row has no date;
  3. the local daily record of the last 14 days, only while the own house is not known;
  4. `pricebook_history` (<= 14 days), its hourly samples first.
- `typical` is the first of:
  1. the provider row's typical, while the provider is fresh (its age is unknown or at most 3 days);
  2. the local record of today (`"stored"`, a provider snapshot the history kept);
  3. the local record of the last 14 days (`"stored"`);
  4. the provider row's typical, even when it is older than 3 days (`"provider"`);
  5. `pricebook_history`'s typical (<= 14 days).
- `longTerm` is the first of: the provider row's longTerm while the provider is fresh; the local record of today; the local
  record of the last 14 days; the provider row's longTerm even when it is older than 3 days. There is no history source.
- `salesPerDay` / `demand`: the provider row's `salesPerDay`, whatever its age (`"provider"`).

Provenance fields:

- `typicalSource`: `"provider"`, `"stored"` (a stored value from an older provider snapshot), `"pricebook_history"`, or nil.
- `longTermSource`: `"provider"`, `"stored"`, or nil.
- `demandSource`: `"provider"`, or nil.
- `lowestAgeDays`: whole days since the lowest's own time (above; today = 0).
- `typicalAgeDays`: whole days since the typical's own sample (today = 0). For an Agio Sync row it is the days since the Agio Sync
  sync. For a desktop-app row it is the days since its own date (see "Age of a desktop-app row").
- `ageDays`: the age of the reference value, `typical` when it exists, otherwise `lowest`.
- `quantity`, `listings`: units and listings counted by the latest local scan within 14 days (nil when none).
- `source`: `"history_today"`, the provider's own source tag, `"history_14d"`, `"pricebook_history"`, `"vendor"` or `"none"`.

A local record or pricebook history sample older than 14 days feeds neither `lowest` nor `typical`. A field with no real source is nil.

## Auction House prices by house

- **Item keys.** A canonical item key is `i:<id>`; a random-enchant item (a ring of intellect, a ring of avoidance) keeps its
  suffix as `i:<id>:<suffix>`, and two suffixes are different items for the live Auction House readings (`HouseLatest`, the
  browse rows, the item list and the price charts of the AH). The Agio Sync pricebook adds a `<id>:<suffix>` row for every
  suffix the Blizzard ingest can name (additive keys under schema 2), and `MarketProviderAdapter` reads it before the
  blended `<id>` row, so `lowest`, `typical` and `longTerm` are per suffix when the file has them and fall back to the
  item's blended values when it does not. The houses export and the per-item Vault routes are still keyed by item id alone.

The houses are `horde` and `alliance` (the player's own faction house, the one of the character) and `neutral` (Blackwater).
`Agio.AH` says which house is open, and the cut of each house is in `docs/spec/01` ("Auction House cut and houses").

- **Own house.** Its price is the reference price of `GetReference` (typical, else lowest), with the rules above. Its
  source is `"provider"` or `"history"`.
- **Other house (neutral).** Its price is the more recent of two real sources; nothing is estimated:
  1. its last known price in `Agio.HouseLatest` (the player's readings while that house was open: browse, search answer or
     full scan), with the time of the reading (source `"scan"`);
  2. the houses file `pricebook_houses.lua` (the `Agio_Houses` addon, see "Houses on demand" above), read by
     `MarketProviderAdapter` (`Bridge.GetHouseItemPrices`): the row's
     `typical`, else its `lowest`, dated by the row's hour (`asOfHour`, the UTC hour key of the row, when the file has that
     column), else by the row's day (`asOfDay`) or by the file's `as_of_date` (source `"provider"`).
     The file is read only when its `region` and `ruleset` are the active scope (for example `us.normal`). A file of another
     market is not read and the mismatch is logged once (`houses.scope`, warn).
- **Routing of readings of another house.** While another house is open (`Agio.AH.IsOtherHouseOpen()`), these readings go to
  `Agio.HouseLatest.RouteReading` and never reach the player's price history or the latest prices of the core:
  - the browse of the Buy tab (`AuctionQueryService.GetBrowseItems`): the history addon is not loaded for that reading and
    the item is not marked as viewed;
  - the cheapest price of a search answer (the central recorder of the query adapter, see "Search answers" below);
  - the full scan (`History.RecordScan`) and the live minimum (`History.RecordLiveMin`), which return before they write.
    Readings of the own house are also written to `Agio.HouseLatest` (the timed last value, every house), and they still go to
    the player's price history as before.
- **`GetHousePrices(itemKey)`** returns `{ own, open, horde, alliance, neutral }`. `own` is the player's faction house
  (`"horde"` or `"alliance"`); `open` is the open house (`"horde"`, `"alliance"` or `"neutral"`), nil while the Auction House
  is closed. Each house is `{ copper, ageDays, ageSec, source }` or nil when no real price exists. `source` is `"scan"` when
  the player's last reading of that house is the price, `"history"` or `"provider"` for the own house otherwise, and
  `"scan"` or `"provider"` for the others. `ageSec` is the exact age for a scan and for a houses-file row with
  `asOfHour` (the other faction and the neutral house included); for a whole-day age (the own reference, a houses-file row
  without the hour column) it is the day count times 86400, and nil under one day, where the day precision says nothing
  about the hours.
- **`GetHouseStats(itemKey, houseKey)`** returns `{ lowest, typical, longTerm, recent, salesPerDay, listings, asOfDay, asOfHour }` of
  the houses file (`asOfHour` is nil in a file without that column). A field that is missing, or not above the file's `no_value` (0 by default), is nil. The result is nil
  when the file has no such item in that house, or when every field is nil.
- **`GetHouseReference(itemKey, houseKey)`** is the `typical` of the houses file, else its `lowest` (copper). It never
  reads a scan.

### House quote and houses availability (`Agio.PriceEngine`)

Read by the Deals window (`Agio_Deals`). Nothing is estimated and nothing is written.

- **`GetHousesAvailability()`** returns `{ connected, houses, fileDay, fileAgeDays, fileAt, fileAgeSec, stale, syncRunning, lastSyncAt }`.
  - `houses.<key>` is true when the file has items for that house. `connected` is `Agio.Sync.IsPresent()` (Agio Sync is
    present: its last sync is at most 4 days old, see `Core/Sync.lua`) and at least one house is present.
  - `fileDay` is the newest `as_of_date` of the present houses; `fileAgeDays` is today minus `fileDay`.
  - `fileAt` is the newest snapshot of the present houses: the largest `asOfHour * 3600` of their rows when the file has the
    `asOfHour` column, else `fileDay * 86400`. `fileAgeSec` (now minus `fileAt`) is set only when `fileAt` is exact.
  - `stale` is true at 24 hours or more when `fileAgeSec` is known, else when `fileAgeDays` is above 1.
  - `syncRunning` is true while the Agio Sync status reports state `"running"`; `lastSyncAt` is its last sync in unix
    seconds. Both come from `Bridge.GetSyncStatus()` (`{ running, state, lastSyncAt }`, from the status file).
- **`Bridge.GetHouseAsOfHour(houseKey)`** is the UTC hour key (unix seconds // 3600) of the newest row of the house, from its
  `asOfHour` column; nil without the column, without a positive value, or for another region or ruleset.
- **`GetHouseQuote(itemKey, houseKey)`** returns `{ house, lowest, lowestSource, lowestAt, lowestAgeSec, lowestAgeDays,
lowestStale, typical, salesPerDay, listings, asOfDay, fileDay, activeListings }`, or nil for an unknown house or when neither
  `lowest` nor `typical` exists.
  - `lowest` is the newest of three candidates, each with the unix time of its value:
    1. the player's last reading of that house (`Agio.HouseLatest.Get`), at its exact time; source `"scan"`;
    2. the own house's latest daily record (`Agio.PriceLatest.Get`), only when the own house has no reading; at the start of its
       day; source `"history"`. Other houses have no such fallback;
    3. the file row: exact at its `asOfHour` when the file has that column, else at the start of its `asOfDay`; source
       `"provider"`. Without a date the row has no time.
       On a tie the reading wins over the record, and the record over the file. `lowestAt` is the chosen time, nil when it has none.
  - `lowestAgeSec` is the exact age in seconds, set only when `lowestAt` is exact. `lowestAgeDays` is the whole-day age.
  - `lowestStale` is true at 12 hours (`PriceEngine.HOUSE_FRESH_SEC`, 43200) or more when the exact age is known, else when
    `lowestAgeDays` is 1 or more; a `lowest` with no known age is stale.
  - `activeListings` is true when a reading or the chosen value is younger than 12 hours, when the own house's record is of
    today, or when the file row's `asOfDay` equals `fileDay`.
  - `typical`, `salesPerDay`, `listings` and `asOfDay` come from the file row; `fileDay` is the house's own `as_of_date`.

## Stores and layout

### Latest prices (core)

- `AgioDB.latestPrices` (`Core/PriceLatest.lua`) keeps the latest value of every item the core has seen, for the
  player's series (region, ruleset and faction), so tooltips, the Sell tab, accounting and the price engine read prices at
  login without the history addon. Each item is one record of seven `;`-separated fields: `day`, `lowest`, `market`,
  `longTerm`, `totalQty`, `listings`, `qtyDay`, in base-36 (an empty field is unknown). Old six-field records decode with
  `qtyDay = day` when `totalQty` is present. Publishing prices only preserves `totalQty`, `listings` and `qtyDay`.
  The day of the last completed Full Scan of each series is stored alongside `passive` (`PriceLatest.FullScanDay`).
- Every reading the history writer receives is published here, for every item, relevant or not (`PublishLatest`).

### Search answers (the central recorder, `Agio.AH.Query`)

Every price an item search answers is stored once, by one recorder of the query adapter, whichever window asked and whichever
item is selected (owner decision, 2026-12-29, #201):

- **Source.** The recorder listens to `COMMODITY_SEARCH_RESULTS_UPDATED` (the item id) and `ITEM_SEARCH_RESULTS_UPDATED` (the
  item key). It reads the event's own item, never the selection of a window, and the search of the Sniper, of My Auctions, of
  the Sell tab, of the Buy tab, of an undercut scan and of the reagent queue alike.
- **Price.** The cheapest priced offer, read from the first row the client lists with a price: the results come sorted by
  price, so no other row is read (`Query.CheapestUnitPrice` relies on the same order). An item search row with a stack keeps
  its unit price (buyout divided by the quantity, the buyout itself for a non-stackable item). A stackable item search row is
  the one the client lists first, which is not always the cheapest per unit: this is a known limit of the first-row rule.
- **Writes.** A priced answer goes to `HouseLatest` for the open house (`RouteReading`, the own house included), and to the
  player's price history (`History365.MarkViewed` and `RecordLiveMin`) only when the open house is the player's own. The live
  price feed is published after the store. Once per answer: no window writes the same answer again.
- **Absence is never the recorder's.** An answer with no priced offer stores nothing in the recorder. An absence (`"-:<time>"`)
  is written only by the caller that knows the empty answer is the item's own: `Query.RecordSearchAbsent(itemKey)`. Today those
  callers are the Buy tab (its selected item, and the offer check that found nobody), the Sell tab (its selected item), and the
  Sniper (an empty answer the client holds in full). An undercut scan records nothing for an empty answer, as before, and the
  reagent queue records no absence (it no longer reads the queue's item for an absence).
- **Protected flows.** The recorder sends no query and changes no event order of the purchase coordinator: it only reads the
  client's results and writes the stores.

### Last house readings (`AgioDB.houseLatest`, `Core/HouseLatest.lua`)

- `AgioDB.houseLatest["<region>.<ruleset>.<house>"][itemKey]` keeps the last unit buyout of an item in a house, read at a
  time. Each entry is one packed string: `"<copper>:<time>"` (copper, unix seconds). An empty answer of a search (no stock)
  is an absence in the same bucket: `"-:<time>"`. The item key is the full normalized key (`i:<id>` or `i:<id>:<suffix>`).
- The entries older than 90 days are dropped. The first access of a bucket in a session prunes it (`house.latest.pruned`,
  info: `removed`, `kept` and the duration).
- The API is `RecordFor`, `RecordAbsent`, `Get` (`copper, time`), `GetAbsentAt` (time), `RouteReading`, `RouteAbsent`,
  `Notify`, `MarkFullScan` and `GetFullScanAt`. The time of the last Full Scan of each house is kept apart, in
  `AgioDB.houseFullScan`.
- The day of the last passive snapshot of each series is stored here too (`PriceLatest.PassiveDay`).

- **Decoded points in memory.** The pricebook history stays packed; the points of an item are decoded when they are read, and those
  of at most 200 items are kept (`MarketProviderAdapter.lua`, `HISTORY_KEEP`). The memory rule is in `AGENTS.md`.

### Usual price per house (`AgioHistoryUsual.usualLow`, `Agio_History/UsualPrice.lua`)

- The usual price is the player's own estimate of the normal price of an item in a house, from the Full Scans only. It lives in
  the load-on-demand addon `Agio_History`, in its own saved global `AgioHistoryUsual` (not in the history series
  `AgioHistoryStore`). It loads with the Auction House, not at login. While the addon is not loaded `GetUsualPrice` returns nil
  and `GetScanDays` returns 0. A Full Scan (of any house, the neutral one included) and the Sniper load the addon first
  (`HistoryStore.Ensure`). Its saved global is bound at this addon's own `ADDON_LOADED`, as the history store is (see
  History above): before it a read answers nothing and a write is not kept, with one `warn` (`house`, `usual.unbound`).
- Only a **complete** Full Scan of a house writes it: the scan's write phase, for every scanned item, with that UTC day's
  lowest unit buyout (`RecordScanRow` in `Data/AuctionScanner.lua`, in the same chunks as the rest of the scan). A
  cancelled, timed-out, failed or empty-refused scan writes nothing. Browses, searches, item reads and the Sniper never write it.
  A later complete scan of the same day replaces that day's value. Items are keyed `i:<id>`, as the scan keys them today.
- Scope: `region.ruleset.house` as `HouseLatest` does (the neutral house and the two faction houses never mix).
- Storage (packed, base-36 whole numbers, a UTC day key = `floor(unix / 86400)`):
  - `AgioHistoryUsual.usualLow["<region>.<ruleset>.<house>"][itemKey] = "<day>:<copper>,<day>:<copper>,..."`, days ascending,
    at most the 14 most recent days of the item.
  - `AgioHistoryUsual.usualLowDays["<region>.<ruleset>.<house>"] = "<day>,<day>,..."`, the days with a complete scan of the
    house, at most 14.
- Reading: only the days of the last 14 (today minus 13 to today) count. `GetUsualPrice` is the median of their lowest prices
  (the mean of the two middle values when the count is even, floored). `GetScanDays` counts the scan days of the same window.
- An entry older than 14 days is ignored at read time and dropped by the first prune of its bucket in a session.
- Size, measured on LuaJIT for 15,000 items x 14 days in one house: about 2.2 MB of saved text (about 134 bytes per item), and
  about 2 ms per 200-item chunk of the write.

### History (`AgioHistoryStore`, addon `Agio_History`)

- The history is a load-on-demand addon, loaded by `Agio.HistoryStore.Ensure(reason)`. It is not loaded at login: the
  first opening of the Auction House or Browse Auction House prepares it in small steps per frame (`Agio.Prewarm.Run`),
  with the reason `ah.open` or `ah.browse`, so a player who never opens them pays nothing for it. Later calls return at
  once once it is loaded. The load is logged as `load.start` (info, with its reason). The other reasons are
  `dashboard.open` (the Dashboard opens), `chart.series` (an Auction House price chart asks for a series) and
  `deals.chart` (the Deals aside chart asks for a series, deferred to the next frame and repainted on
  `PRICE_HISTORY_CHANGED`).
- **When the store is bound.** The client runs the addon's files, then sets the saved global `AgioHistoryStore` (a fresh table
  from the account's saved data, or nothing when the account has none), then fires `ADDON_LOADED` for `Agio_History`. The
  store is bound at that `ADDON_LOADED`, once per session, and `Load` runs right after the bind (it rebuilds the core latest
  map when the series changed and schedules the retention purge). Nothing binds, creates or keeps a reference to the global
  before it: the files run without touching it, and every read goes to the global itself, never to a table cached earlier.
  - Before the bind a read answers an empty store and a write is not kept. The first such call logs one `warn`
    (`history`, `store.unbound`). No client path asks for the store before `ADDON_LOADED`.
  - `Agio.HistoryStore.Ensure(reason)` returns true only when the store is bound; `PRICE_HISTORY_CHANGED` is emitted after the
    load. A load that returns without a bound store is an `error` (`load.failed`, with `filesRun`) and the retry
    waits a minute, as a failed load does.
- **Relevance (`Agio.HistoryStore.IsRelevant`).** Only the items that matter to the player keep a history: owned stock, a
  ledger movement in the last 90 days, a favourite, a shopping list item, a sniper item, or an item viewed in the Auction
  House in the last 14 days (`History.MarkViewed`). Every other item has only its latest price.
- **Layout (`AgioHistoryStore`, schema 4, `HistoryCodec.SCHEMA`).**
  - `prices[series][itemKey]`: one string with every daily record of the item, `"dayKey:record|..."`.
  - `hourly[series][itemKey]`: one string with the market price of every hour the item was sampled, `"hourKey:market|..."`.
  - `viewed[itemKey]`: the UTC day of the last browse or selection in the Auction House.
  - `meta`: bookkeeping (the last full scan and the passive scan days).
  - `itemKey` is in canonical form (`i:<itemID>`). Item names are not stored.
- **Record.** A daily record is `"min;market;longTerm"` in base-36 whole numbers (copper), an empty field when unknown. A
  day with full-scan facts appends `";totalQty;listings"`. An hourly sample holds the market price only.
- **Retention (`HistoryCodec`).** Hourly samples are kept for 7 days (`HOURLY_RETENTION_HOURS = 168`); an older hour is
  averaged into the daily record of its day. Daily records are kept for 90 days (`DAILY_RETENTION_DAYS = 90`).
- **Writers (`History365`).**
  - `RecordScan` (full scan and passive browse capture): the day gets the scan's `lowest`, `totalQty` and `listings`. It
    never writes `market` or `longTerm`. For a relevant item with a market price (the provider's `typical`), it also
    buffers the hour's market sample.
  - `RecordSnapshot` (provider daily snapshot): the day gets `lowest`, `market` and `longTerm` from the provider.
  - `RecordLiveMin` (browse and search readings, deferred to the next frame): the day gets the live minimum, with the
    provider's `typical` and `longTerm` when they exist.
  - Every daily write of a relevant item also buffers the hour's market sample. A later reading in the same hour replaces it.
  - A daily write keeps the stored values where the new reading is nil.
- **Flush.** The hourly buffer is stored by `History.FlushHourly()` on `AUCTION_HOUSE_CLOSED`, on `PLAYER_LOGOUT` and at the
  end of every Full Scan, then the `PRICE_HISTORY_CHANGED` event is fired and the open charts refresh from the saved samples.
  Readings taken while the Auction House is closed wait in memory for the next flush.
- **Store shape.** The history addon reads and writes only the current `AgioHistoryStore` shape; data conversion is
  handled outside the addon (§12 of the redesign spec).

## Chart ranges (`1D`, `7D`)

- `Agio.PriceEngine.BuildHourlySeries(own, fill, range, nowHour)` builds both the `History365` path and the pricebook-only
  fallback, so the two give the same shape. `own` is the stored hourly market price per hour key; `fill` is the pricebook
  history of the item (`lowest`, `typical`).
- `1D`: **24 hourly slots**, one per hour of the 24 hours that end with the current hour (the right edge is the current
  hour). Each slot carries `at`, `label` (`HH:00` on the local day of now, `d-N HHh` on an older local day).
- `7D`: **28 six-hour buckets** aligned to the local clock (00, 06, 12, 18), over the 28 buckets that end with the
  current one. Each bucket carries `at`, `label` (its first hour), `axisLabel` (`Today` or `-Nd`), `lowest` and
  `typical`. A bucket's `lowest` is the minimum of its hours' `lowest`; its `typical` is the average of its hours'
  market prices, rounded to the copper.
- The reading of an hour is its stored market price (`typical`) when there is one, else the pricebook `typical`; its
  `lowest` comes from the pricebook history only.
- **Gaps:** a slot or bucket with no reading keeps its `at` and label but has no `lowest` or `typical`. The chart breaks
  the curve there and never interpolates across it. A series where no slot holds a reading is `{}` (empty state).
- **The Vault history is one point per hour.** `POST /v1/exports/history` repeats the last known price for every hour
  without a stored change, so a fresh file fills `1D` and `7D` with their 24 and 168 points. The chart still breaks on a
  slot with no reading (an old file), and never interpolates.
- `14D`, `30D`, `60D` and `90D` are one point per stored day with a reading, inside their window. An unknown range, such as
  `1A`, returns an empty series. `GetSeries` never fills a historical average: the side chart computes the missing ones
  from the `90D` series (see "Historical line" in `docs/spec/03-AH-UI-AND-FLIP-RADAR.md`).
- The price charts (the Auction House side chart) list the ranges in the order `1D 7D 14D 30D 60D 90D`. A range longer than the
  downloaded history (`priceDownload.historyRange`, below) is disabled with a tooltip; when the current range is no longer
  downloaded, the chart moves to the longest downloaded one.
- An LRU cache of 128 decoded items feeds the charts.

## On-demand history requests (`HistoryWanted`)

`Core/HistoryWanted.lua` tracks distinct UTC view days (`AgioDB.viewedDays`, one packed string per item: its UTC day keys
joined by `,`; 14-day window, `>= 3` days -> `viewed`) and
permanent chart requests (`"Request history"` / `"Pedir historial"`, `AgioDB.historyRequested` -> `requested`), merges
them with `HistoryStore.BuildRelevance` (stock, 90-day ledger, favorites, shopping lists, sniper -> `relevant`), and writes
`AgioDB.historyWanted` (version 1, integer item IDs, `requested > relevant > viewed`) at `PLAYER_LOGOUT` for Agio Sync
Agio Sync.

## Price download preference (`AgioDB.priceDownload`)

The price download is the input of Agio Sync: it says how much price history Agio Sync keeps for the addon, for which items
and which auction houses. It is a core preference (`Core/PriceDownload.lua`, declared in `Core/ConfigSchema.lua`, read and
written through `Agio.Config.Get` / `Agio.Config.Set`), stored in the saved variables as a table that Agio Sync reads from the
file. Its names are a contract with Agio Sync:

```
{ version = 1, historyRange = "30D", historyItems = "own", houses = { neutral = true, other = false } }
```

- `historyRange`: `none`, `1D`, `7D`, `14D`, `30D`, `60D` or `90D`. Default `7D` (the Light preset).
- `historyItems`: `own` (the items the relevance of `HistoryWanted` names: owned stock, sold, bought, favorites, lists, viewed)
  or `all`. Default `own`.
- `houses.neutral` (Blackwater) and `houses.other` (the other faction's house): booleans. Default `false` and `false` (the Light
  preset). The
  player's own faction house is always downloaded and is not in the table.
- Validation (`PriceDownload.Sanitize`): an unknown value falls back to its default and is logged as `priceDownload.invalid`
  (warn); a missing field takes its default without a log.
- Presets (the Welcome's choices): `light` (7D, own, Blackwater off, other faction off), `recommended` (30D, own, Blackwater on)
  and `full` (90D, all, Blackwater on, other faction on). `light` is the default (`PriceDownload.Defaults`, the value of a fresh
  profile and of an invalid field).
- Memory estimate (approximate: the rows of the in-game memory report, with the measured sizes of the compact form). `PriceDownload.EstimateParts(choice)` returns its two parts in MB:
  `pricesMB`, the current prices of the houses the choice downloads (the own faction's about 1.4 MB, Blackwater about 0.7 MB, the
  other faction about 1.4 MB), and `historyMB`, the price history. `EstimateMB` is their sum. `EstimateRoundedParts` rounds each
  part to whole MB for the windows ("Current prices ~2 MB · History <1 MB"); a history above zero and below 1 MB reads "<1 MB".
  The history costs about 0.06 KB per item plus about 4.8 bytes per point: `1D` has 24 points, `7D` 48, and a daily range 48 plus
  one per day (`all` is about 7,800 items with data, `own` 500 items).
- The preference is edited in Configuration > Data (only while Agio Sync is present) and by the Welcome's price step; see
  `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`. The addon writes the preference only; the download itself is done by Agio Sync,
  after `/reload` and the next Agio Sync update.

## Full scan (`AuctionScanner`)

- `C_AuctionHouse.ReplicateItems()` is read in chunks across frames. The listener of `REPLICATE_ITEM_LIST_UPDATE` is
  registered once, when the scanner loads, so it hears the lists of every request: ours and those of other addons
  (the server data is shared).
- Two sources feed the same read pipeline (`source` = `own` or `external`):
  - `own`: our press sends `ReplicateItems` and the scan waits (`waiting`) for the event, up to 120 s. A list that arrives while it waits is ours: a list that reads 0 items, or is not readable yet, keeps the same scan waiting for the next update. If 30 s pass with no replicate event at all, the status turns `slow` (once, logged as `fullscan.slow`, warn): the scan is not cancelled and keeps waiting until a list arrives or the 120 s timeout ends it.
  - `external`: the event arrives while no scan runs and our press is not waiting. The scanner waits until no `REPLICATE_ITEM_LIST_UPDATE` has come for 0.5 s (settle time; the client sends one event per chunk while a list arrives). Then it checks again that the window is open, that no Sniper or purchase/posting guard is active, that the list was not read to its end less than 5 s ago, and that the list is readable with more than 0 rows; then it reads the list (`fullscan.external.*`). Every later event restarts the settle, and a list that keeps arriving is read 120 s after its first event at the latest. An event while a read runs is ignored. It is not proof of another addon: our own request answered late arrives the same way, so `external` is used in the logs only.
  - Both: when the read reaches the end and the list has grown meanwhile, the new rows are read before anything is written (`fullscan.list.grown`).
- For each listing the unit price is `floor(buyout / count)`; a listing without a positive buyout is ignored.
- Per item the scan keeps: the lowest unit price, the total units (sum of `count`) and the number of listings.
  Those facts are written to the day with `RecordScan`. The scan writes no market value.
- While the neutral house is open, the scan is a reading of that house: it is routed to `Agio.HouseLatest` (see "Auction House prices by house").
- If our own press gets no readable list within 120 s, the scan first checks whether the replicated data is already readable: if so it processes it (`fullscan.recovered`). Otherwise it ends as `empty` when the server answered during the wait with a readable list of 0 items (`fullscan.empty`), and as `timeout` when it did not answer (`fullscan.timeout`). On `timeout`, the scanner records `unfinished = "timeout"` in memory for that house.
- **Unfinished scan & Continue (per house, in memory)** (#231). Each auction house tracks whether its last Full Scan is unfinished (`"closed"` when the Auction House closed before completion, or `"timeout"` when no answer arrived in 120 s). The state lives in memory only:
  - Closing and reopening the Auction House keeps it for that house; another house does not show it.
  - After a page reading that did not finish, the state is `"pages"`.
  - Only a complete Full Scan (including a list that finished arriving right before the window closed), a finished page reading, or a page reading that the player stops with the button clears it for that house. It is not kept after `/reload`.
  - **The turn decides the button.** Continue is offered only while the 15-minute turn is spent: it is the last resort while a Full Scan cannot be asked for. With a free turn the button is Full Scan, after a cut scan and after a page reading that did not finish. The only exception is a scan with no answer (next line). A page reading that runs when the turn becomes free goes on, and the button is Stop until it ends.
  - **A scan with no answer** offers Continue until 15 minutes after its request, then the button is Full Scan again. A silent server usually means that the turn is spent although Agio does not know it, so the cooldown does not start (`remainingCooldown` stays as it was) and no text says that the turn is spent. The request time is kept per house. A page reading that does not finish inside that time keeps it; a finished page reading, the player's Stop, a finished Full Scan or a later cut scan removes it. If Agio learns that the turn is spent (another addon's request), Continue also stays until that turn is free.
  - The timeout notice mentions Continue exactly when the button has it: `FULL_SCAN_FINISHED` carries `offerPageScan`, read from the status at that moment.
  - A late list clears nothing when it arrives: only the Full Scan that reads it to its end does. The page reading ends when that read starts.
  - Continue starts the page-by-page fallback. Nothing starts automatically.
- **Page-by-page fallback** (#231). The page scan is **only** the fallback for an unfinished Full Scan while the turn is spent, or probably is after no answer: offered with the **Continue** button, never started by itself, and never run after a Full Scan that worked. When started by the player's click (`StartPageScan`), the scanner sends normal browse requests through `Agio.AH.Query.Browse` and `Agio.AH.Query.RequestMoreBrowse` (`owner = "pagescan"`, yielding to player requests via `AuctionGate`) and reads `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` / `AUCTION_HOUSE_BROWSE_RESULTS_ADDED`:
  - **1. Any other browse query ends it.** The reading owns the browse results only while nobody else sends a browse query. When another one goes out, of any kind (a search, a category, a scroll, the Sniper, a list refresh, another addon: `Api.OnBrowseSent`), the reading ends at once: it saves what it read, keeps Continue (while it is offered, see above) and says once that it stopped and how many items it saved. It never restarts by itself. Continue starts from page 1.
  - **2. Everything else only pauses it.** An item search, a purchase, a posting, combat (`ShouldPauseFullScan`, #220), a waiting player request or the client's throttle hold the next page, and the reading goes on with the same page. It never takes the gate's waiting place. Its first query also waits until every browse query sent before it, of Agio or of another addon, is answered or lost (15 s, `Query.IsBrowseSettled`), so its first answer is its own. A query that its module gave up (a stopped Sniper) still counts, because its answer can come. A wait of 120 s in a row ends it.
  - **3. Its answers are its own.** `Query.IsPageScanAnswer()` tells whether the browse results of the client are of the reading, also when they arrive after it ended. The Buy tab, the quick list and the Sniper leave those events alone: no list takes them, no item is marked as viewed, and the rows are not converted again. An answer equal to the one before, which was of somebody else, can be the same event sent twice: the reading ignores it once. Its question is closed when it has its answer, so it puts no batch of a search with several texts in doubt (`docs/spec/03`, "Several texts: the batches").
  - **4. "Finished" means the last page.** Only an answer of its own query with `HasFullBrowseResults` finishes it. In every other case Continue stays for as long as it is offered (see above): closed, ended by another query, no answer, a wait too long.
  - **5. One end, one notice.** `FULL_SCAN_FINISHED` is sent once per reading, with `pageScan = true`, the items it saved, its own duration and its own house. The event is not a Full Scan: other addons are not told.
  - Each `BrowseResultInfo` row is keyed with `Api.KeyString(entry.itemKey)`. That key keeps the suffixes apart and joins the item levels, as a Full Scan does, so the lowest `minPrice` of each key in the reading is the one saved. `minPrice` is a unit price (never divided by `totalQuantity`).
  - A page with no answer in 10 s, or that brought no new row, is asked for again up to 2 times in a row; then the reading ends as `failed`. A page whose rows have only bids is a page like any other.
  - It never marks the house as fully scanned (`HouseLatest.MarkFullScan` / `UsualPrice.MarkScanDay`, #246).
- **Stackable item comparison (QA only)** (#231). The claim that the game's replicate list misses auctions of stackable items is not proved and no prices are corrected yet. `Agio_QA` provides `Agio.QA.CompareStackable` (using an optional `AuctionScanner.SetDebugRowHook` that is `nil` in normal play) to compare the last Full Scan with a follow-up search across 10 stackable items and print both numbers per item.
- **Another addon's request** (#212). A secure hook on `C_AuctionHouse.ReplicateItems` notes every request while the Auction House
  is open; Agio's own is told apart by a flag raised around its call. From another addon's request until a list is read or
  120 s pass, the status carries `otherAddon = true`; its list is read by the `external` source above. The 15 minutes count from that
  request, also when its list never arrives. A request made while the 15 minutes already run does not move them. Logged as
  `fullscan.other_addon.requested`.
- **Account with limits** (#227). When `IsTrialAccount`, `IsVeteranTrialAccount` or `IsRestrictedAccount` is true our press is refused
  at once with the reason `limited_account`: the server would not answer it.
- **Giving way** (#220). The reading and the saving pause for 3 s after the player's own `search`, `browse`, `bid`, `commodity`, `post` or
  `cancel` request (`Gate.OnRequestSent`), then go on by themselves. The background kinds (`refresh`, `owned`, `sniper`) do not pause them. After
  15 s in a row of giving way the scan goes on anyway, until 3 s pass without a request: it always ends. What was read is kept.
- Our press is refused before sending, with its reason, when a scan runs, the AH is closed, the Sniper is active, a
  purchase, bid, posting or cancel is in flight (busy), the client's message system is throttled, or the 15 minute
  cooldown runs. The refusals are logged as `fullscan.blocked` with the busy flag and the request that holds it, the
  throttle state, the Sniper state and the scan state.
- Cooldown 15 minutes, started by every list read to its end (own or external) when no cooldown is already running, by another addon's request, and by an own request
  cancelled because the Auction House closed (it counts from the moment of that request, #213). Reading another addon's list does not move a cooldown that its request already started. An external read is blocked while
  the AH is closed, busy, the sniper is active or in combat (paused and resumed); our press is blocked by the same
  guards plus the cooldown.
- When another addon's list is discarded (`fullscan.external.dropped` or `fullscan.external.ignored`), the `otherAddon` state ends at once.
- `FULL_SCAN_STATE` carries `{state, source, progress, total, remainingCooldown, startedAt, slow}`: `source` is the source of
  the running (or last) scan, `startedAt` is the `GetTime()` second of the start (nil while idle), `slow` is true while our own
  wait is past 30 s without an answer (see above). The writing phase
  counts the items saved in `progress` / `total`.
- Every scan ends exactly once with the event `FULL_SCAN_FINISHED` (`Agio.Contracts.EVENTS.FULL_SCAN_FINISHED`), emitted
  after the state is back to idle, with `{ outcome, items, durationSec, source, remainingCooldown }`:
  - `done`: the items were written (`items` = distinct items updated). The cooldown starts when none is already running (an external list keeps the request's cooldown).
  - `empty`: the server returned 0 items (`items` = 0), also when the wait ends after a readable empty answer. The cooldown starts.
  - `timeout`: no answer within 120 s (`items` = 0). No cooldown. `offerPageScan` tells whether the button offers Continue. Only our own press can time out.
  - `failed`: `ReplicateItems` was refused, or the replicated data is not readable (`items` = 0). No cooldown.
  - `cancelled`: the Auction House closed before the list arrived (`items` = 0), or while the list was still arriving (the prices read are kept, the scan is not marked complete and `items` = distinct items written). The scanner records the time of each replicate event of the scan; at the close, the list counts as finished only when at least two events came and the quiet time since the last one is at least 1.5 times the longest gap seen between events and never under 0.1 s (parts can come in neighbouring frames), or the settle time (0.5 s) when no gap was measured (events in the same frame). With one event, or less quiet time, it is partial. The cooldown counts from the request, and the cancel notice shows the real remaining time.
- **Notice when the next one is ready** (`Agio.FullScanReady`, `Agio/Data/FullScanReady.lua`, #214). Every cooldown start stores its end in
  `AgioDB.fullScanReadyAt` (account-wide, readable without the history addon). When that moment comes the stamp is cleared and,
  with the preference `fullScanReadyNotice` on (off by default) and the Auction House closed, one `info` toast says so. In combat the notice
  waits for the end of the combat. It is armed again at login, so it survives `/reload` and a change of character; a moment that passed
  more than 15 minutes ago is cleared without a notice.
- On `done`, the complete scan also writes the usual price of every item and the scan day of the house (see "Usual price per house").
- On `done`, the scan's hourly samples are stored at once, the session's live minimums are dropped, and the Buy lists
  re-render from the stored latest prices without any list query; the selected item is searched once (see
  `03-AH-UI-AND-FLIP-RADAR.md`).
- The scanner prints nothing: the Auction House window shows the notice of the event (see `03-AH-UI-AND-FLIP-RADAR.md`).
- Logs: `fullscan.list.settled` (info, once per scan: the final size of the list and `replicateEvents`); `fullscan.external.ignored` (once per scan and reason, for an external list that is not read); `fullscan.external.pending`, `fullscan.external.started` and `fullscan.external.dropped` for an external list; `fullscan.done`, `fullscan.empty` and `fullscan.timeout` carry `replicateEvents`, the number of replicate events of the scan. `fullscan.done` also carries how long each part took (#228): `waitMs` (request to first event), `arriveMs` (first event to a settled list), `readMs`, `saveMs`, and `pausedMs`, the time paused inside the last two.
- **Notice for other addons** (`Agio/Core/PriceNotice.lua`, #229). `HOUSE_PRICES_UPDATED` is also announced outside Agio as
  `EventRegistry:TriggerEvent("Agio.PricesUpdated", house, source)`, with `house` `horde`, `alliance` or `neutral` and `source` `fullscan`, `browse` or
  `search`. Readings of one house and source that come less than 1 s apart make one notice, sent 1 s after the last one. It carries no price.

## Daily passive provider snapshot (`AuctionScanner.StartPassiveScan`)

- The Auction House window starts it when it opens (`AHFrame`), after it has ensured the history addon. It runs once per UTC
  day and series (the day is kept by `PriceLatest.PassiveDay`).
- It reads `Agio.MarketProvider.GetItemPrices(key)` for every item of the provider, in chunks of 150 items per tick (0.05 s).
  An item with a lowest, typical or longTerm value is published to the latest prices (always) and recorded in the history
  with `History365.RecordSnapshot` when the history addon is loaded (the history keeps only the relevant items).
- It pauses while the player is in combat or the Auction House is open, and retries after 2 s. It logs `passive.done`
  (info) when the whole list is read.

## Time and runtime

- Game code reads time with `time` or `GetServerTime` and durations with `GetTime`. It does not use `os`, `io`,
  `require`, `package`, `dofile` or `loadfile`.

## Tests

`tests/client_order.lua` runs the client's load order with the real files, in three luajit sessions per scenario (the files, the
saved globals restored as fresh tables, `ADDON_LOADED`, the login, the logout that writes them). The `Agio_History` scenario
writes and reads back the daily, hourly, viewed and usual prices across the sessions.
`tests/price_local.lua` covers: the packed record (3 and 5 fields), the full-scan facts and the latest-wins rule, the scan
through the real replicate handler, the no-provider and no-seed cases (nothing estimated), seed provenance, the
14-day and `maxAgeDays` limits, provider provenance with per-field ages, `GetAvailability`, the cost and sell values,
and a source guard that keeps the provider name to the adapter access.
`tests/house_prices.lua` covers the other houses: the last known price (`HouseLatest`), the routing of their readings away from
the history, the houses file (`GetHouseItemPrices`, the scope check) and the readers `GetHousePrices` and `GetHouseStats`.
`tests/saved_prices.lua` covers the saved copy: the winner of each kind, an update, the limits, the realms, the load order and the
memory. Its sessions run the client's load order with the files of the package and compare the player's own saved data byte for
byte. `tests/house_source.lua` covers the choice between the file, the copy and the website download. `scripts/saved_copy_bench.lua`
measures load time, memory, file size, packing and reading with synthetic data of a real size, and proves in stock Lua 5.1 that the saved files load.
`tests/price_rows.lua` covers the compact form: the vectors of the contract, random tables against the raw readers, the values that do
not fit, the broken rows and the history. `tests/memory_budget.lua` keeps three houses and the history under 10 MB.
`tests/packed_rows.lua` covers the packed rows (`Core/PackedRow.lua`: the empty and missing fields, the decimals, `Field`, the
bounded cache), the same reads from table rows and from packed rows, and the packed `houseLatest` round trip.
`tests/external_provider_fallback.lua` covers the desktop-app data: the character's house and region blocks, the other
faction's house, the item levels that are not read, the region blocks and the rows without a date or older than 14 days that
give no price, the price API (demand only, not divided), the age of a desktop-app row in
`GetPrice` with and without Agio Sync, and the choice between an Agio Sync row and a desktop-app row.
`tests/latest_prices_after_close.lua` covers the rule of the search answers ("Search answers" above): for each source of an
open-house price (browse, a refresh run, an item search of the selected item or of another one, a commodity search, My Auctions,
the Sniper, a Full Scan), the reading made at T is still the price after the house closes: it beats an Agio Sync row older than T,
loses to a newer one, and reads the same in `GetPrice`, `GetReference`, `GetHouseQuote` and `GetHousePrices`. It also covers the
neutral house (never the own price), the empty answers that are not an absence, the item the answer names, and a save and a load.
