# 08 - Professions: Profit Advisor, Craft queue, Materials, Alts and Craft Overlay (Agio_Professions)

## 1. Scope

`Agio_Professions` owns the Professions window (its four sections: **Recipes**, **Materials**, **Missing recipes** and
**Cooldowns**), the floating **Material list** widget, the craft queue and its **Craft Next** action, the live profit
overlay and reagent search inside Blizzard's profession window, and the Professions page of the configuration window.

The window is docked to the right of Blizzard's profession window. It opens by itself only when the player turns that on (section 3); otherwise the player opens it from the
minimap menu or from the profession icon on the game's window, and it closes with that window. Escape does not close
the Professions window (`escape = false`, no `UISpecialFrames` entry); the floating material list is its own window and
stays open when the profession window closes. Crafting still happens in Blizzard's window, and also one item at a time
with **Craft Next** (D9), which the player starts with a click.

Target client: WoW Forever (`wowf`, `## Interface: 16001`, Lua 5.1). Every client call is guarded with
`Agio.SafeCall`; an empty or uncached client value is shown as an empty value (`—`, empty list), never invented.

- **Guided tour:** the Professions window (`advisor`) and the floating Material list (`matlist`) have tours covering their main sections. Each starts by itself once after the welcome is finished and can be run again from the title bar `?` button; see "Guided tour" in `01-CORE-API.md`.

## 2. Runtime files and load order

`Agio_Professions/Agio_Professions.toc`:

```
Core\CraftMath.lua
Core\HubNames.lua
Core\HubPrices.lua
Core\ProfessionsStrings.lua
Core\HubSettings.lua
Core\AdvisorModel.lua
Core\ProfessionCooldowns.lua
Core\CraftQueue.lua
Modules\CraftProfit.lua
UI\ProfessionsOverlay.lua
UI\MaterialList.lua
UI\QueueAside.lua
UI\MaterialsTab.lua
UI\AltsTab.lua
UI\UnknownTab.lua
UI\RecipesTable.lua
UI\Advisor.lua
UI\ConfigProfessionsPage.lua
```

Design rules:

- **Pure logic, dumb UI.** `Core/AdvisorModel.lua`, `Core/CraftQueue.lua`, `Core/ProfessionCooldowns.lua` and
  `Modules/CraftProfit.lua` do not create frames; `UI/Advisor.lua`, `UI/RecipesTable.lua`, `UI/QueueAside.lua`,
  `UI/MaterialsTab.lua`, `UI/MaterialList.lua`, `UI/AltsTab.lua`, `UI/UnknownTab.lua` and `UI/ProfessionsOverlay.lua`
  render their rows and labels.
- **Prices and identity.** Prices only through `Agio.PriceEngine` / `Core/HubPrices.lua`; item identity only through
  the canonical `i:<id>` key; AH cut only through `Agio.Money.NetAfterCut`. Characters and their professions live in
  the core registry (`addons/Agio/Core/Characters.lua` and `Core/PlayerSkills.lua`).
- **Language.** Code and logs are English; player text comes from `Core/ProfessionsStrings.lua` (namespace `prof`) in
  neutral Spanish and English, follows `uiLanguage` live, and uses the shared item-search placeholder and tooltip
  (`theme.search_placeholder`, `theme.search_tip`).
- **Taint.** Blizzard frames are never replaced. The overlay uses weak-key tables, `hooksecurefunc` and scripts added
  to Blizzard's own buttons.
- **Player clicks only.** The addon selects no recipe in the game's window. It opens a profession in the client and sends
  a craft only from a hardware click: the profession picker (secure buttons, `UI/ProfessionMenu.lua`) and Craft Next
  (`C_TradeSkillUI.CraftRecipe`). See the exception in `AGENTS.md`.

## 3. Professions window shell (`UI/Advisor.lua`)

- Built on the shared window shell `Theme.Window.Create` (key `advisor`, layout key `profAdvisor`, frame
  `AgioProfitAdvisor`). Its size comes from `Theme.Window.SIZES.advisor`: default 860x580, minimum 700x420, maximum
  1200x900. The shell makes it movable and resizable and saves it under `windowLayout.profAdvisor`.
- Four navigation sections (in order): **Recipes** (`recipes`, default, icon `hammer`), **Materials** (`materials`, rail
  label `Mats.`, icon `bag`, no aside), **Missing recipes** (`missing`, short label `Missing` / `Faltan`, icon `search`;
  see section 4b), and **Cooldowns** (`alts`, icon `users`; the visible tab label is `Cooldowns` in es and en). Legacy
  section IDs map automatically (`profit` -> `recipes`, `unknown` -> `missing`).
  The sections follow the active navigation mode (`Theme.Nav`: bottom tabs, side bar or icon rail) and relayout live on
  a look or navigation change.
- It docks with `TOPLEFT` to `ProfessionsFrame`'s `TOPRIGHT` plus `DOCK_OFFSET_X = 66`, clearing the native profession
  icon strip, at its default size. A saved position wins. "Reset size and position" in the configuration page clears
  it, restores the default size and docks again.
- By default it never opens by itself: `TRADE_SKILL_SHOW` only captures data (see section 8). It opens
  only when the player asks: the "Profesiones" entry of the minimap menu, or the profession icon on the game's profession
  window (section 3b). Opening it shows the Recipes section. Once open it follows a change of profession made by the player,
  and its own profession picker keeps it open. With the preference `profHubOpenWithProfession` on ("Abrir Agio al abrir una profesión" /
  "Open Agio when you open a profession", off by default, owner decision) it also opens with the profession the player opens, one
  frame after `TRADE_SKILL_SHOW`, or at the next `TRADE_SKILL_LIST_UPDATE` when the client has not named the profession yet. It
  opens once per profession until the game's window closes, so an advisor the player closed stays closed; another player's
  linked profession never opens it. It closes on `TRADE_SKILL_CLOSE` (the game's window closed), with its own
  close button, and never comes back by itself. Escape does not close it: it is not in `UISpecialFrames` and has no Escape
  registration. When Escape closes Blizzard's profession window, the Advisor closes with it.
- **General page.** The game's profession window has a page with every profession and none open (`ProfessionsFrame.BookPage`,
  `Advisor.InOverview`). There Recipes and Missing recipes show an empty page, without the side panel, that asks to choose a
  profession (`adv_prof_choose`, `adv_overview_hint`), whatever profession is still open behind it; Materials and Cooldowns work as
  always. The icon of section 3b and the preference `profHubOpenWithProfession` open the Advisor there too. A
  `TRADE_SKILL_CLOSE` behind that page leaves the Advisor open; hiding the game's window closes it.

## 3a. Changing profession at once (`Core/ProfessionCache.lua`)

- A change of profession refreshes on the next frame (`TRADE_SKILL_SHOW`, or the `TRADE_SKILL_LIST_UPDATE` that ends the
  client's own change, `IsDataSourceChanging`); the other refreshes keep their 0.6 s grouping.
- The rows of each profession are kept for the session (a view, by profession name and signature). A profession with a view shows
  it at once and its rows are built again silently. The output index keeps the outputs of every profession of the session, so
  going back to one reads nothing.
- The index, the rows and the background work run in slices of 3 to 4 ms per frame (`debugprofilestop`).
- **Background reading.** The recipes of the open profession are saved per character when the client lists them
  (`Agio.db.profRecipes[<character key>][<profession name>] = { all, learned }`; never another player's, a guild's or an NPC's).
  The first opening of the game's window in a session builds the views of all the saved professions, one after another, out of
  combat and while the Advisor builds nothing. The client only lists the recipes of the profession that is open, so one that was
  never opened with Agio must be opened once; from then on it is ready in every session.

## 3b. Profession icon on the game's window (`UI/Advisor.lua`, shared piece `Agio.NativeReturn`)

- The game's profession window (`ProfessionsFrame`, a Blizzard frame loaded on demand) shows an icon just left of its close
  button, tooltip "Abrir Agio" / "Open Agio" (`prof_native_tip`). It is Agio's mark (`minimap_mark`, tinted with the accent). It sits left of the window's maximise/minimise button (`MaximizeMinimize`) while that button is shown, else left of the X, and follows the button when it shows or hides (read only). It
  is built on the shared piece `Agio.NativeReturn` (`addons/Agio/UI/NativeReturn.lua`, specified in
  `docs/spec/03-AH-UI-AND-FLIP-RADAR.md`, "Back to Agio").
- The icon shows only while `ProfessionsFrame` is on screen and the module `Agio_Professions` is on. The game's window is
  never parked or moved, and the icon never hides or replaces it.
- A click opens the Advisor for the profession that is open, when it is closed. When the Advisor is already open, a click
  brings it to the front and does nothing else (it keeps its section, rows and place).
- When the window cannot open (no advisor model, or the client names no open profession: a character or a view with no
  profession data), a toast says so (`prof_native_no_data`, es "Agio no tiene datos de esta profesión.", en "Agio has no data
  for this profession."). Nothing happens in silence.
- The icon is created when the profession window exists: at `TRADE_SKILL_SHOW` and after `ADDON_LOADED` of
  `Blizzard_Professions`.
- Title: the profession name from `C_TradeSkillUI.GetBaseProfessionInfo().professionName` (`adv_title_prof`). Each section
  has its own header title and subtitle:
  - Recipes (`recipes`): "Recipes" and the profession picker.
  - Materials (`materials`): "Materials" and the number of material rows for the queue (purchase leaves).
  - Missing recipes (`missing`): "Missing recipes" and the recipe counts.
  - Cooldowns (`alts`): "Cooldowns" and the number of characters with a profession.
- Title bar gear (`adv_gear_tip`, icon `gear`): a `Theme.Menu` with the house cut (`profHubAHFeePct`: Auto, 5 %, 10 %,
  15 %) and the data age (`profHubMinDataAgeDays`: 1, 3, 7, 14, 30 days). It shows and writes the same keys and labels as
  the configuration page through `HubSettings`.
- Footer: on Recipes the hint to click a recipe for its materials and sub-recipes, and the recipe count, or a
  "calculating i/n" status while the rows build. On the other sections the status is the number of recipes in the queue.
- **Recipes (`UI/Advisor.lua` + `UI/RecipesTable.lua` + `UI/QueueAside.lua`):** the toolbar has the shared item
  search (`Buscar (separa con ;)`), ONE **Filtros** button (`Theme.Choice.CreateFilterButton`), **Buscar recetas que
  faltan** (opens `missing`), and reload. Columns are **Recipe | Cost | Sale | Profit | %MKT | Demand** plus **IN QUEUE**
  pinned on the right outside the horizontal scroll (`-`, typed number 0..999, `+`, and **Max N** always visible,
  including at 700 x 420; **Max N** depends only on bag materials via `AdvisorModel.MaxCrafts` cached per build and
  invalidated on bag updates, not missing prices). Clicking a recipe expands its materials and sub-recipes inline with a
  summary total line and **Buscar materiales (N)** button (`adv_search_mats_count_btn`).
- **Favorites and ignored recipes (per account):** stored in `AgioDB` (`profFavorites` and `profIgnored`, `Page.STATE`).
  Each recipe row shows a bookmark ribbon (`Agio.Theme.Icons.PaintFavoriteMark`, 14x14 hit area with tooltip) over the
  top-left corner of the icon and an ignore/restore icon (`Agio.Kit.CreateIgnoreButton`). Ignoring a recipe shows one
  floating undo toast (`Theme.Toast.Create` + **Deshacer** / **Undo**, auto-hiding after 6 s and cleared on close,
  profession change, or restore all) instead of a permanent banner. Favorites sort first when not viewing ignored recipes.
- **Filtros menu:** **Mostrar** (`Con ganancia`, `Con materiales en bolsas` via `AdvisorModel.MaxCrafts`, `Solo
  favoritas`, `Solo vendibles`), **Recetas** (`Conocidas` / `Todas`), **Precio** (`Mínimo` / `Mercado`), and
  **Ignoradas** (`Ver ignoradas (N)`, `Restaurar todas`). A badge counts the changed groups.
- **Missing recipes (`missing`, former `unknown`):** covers only the open profession and only the recipes sold on the Auction House
  (section 4b), has no profit column, keeps **Buscar todas en subasta** always visible in the header (disabled when the list is
  empty), and shows an info note saying that only auction-sold recipes are listed.
- **Item tooltips:** every row with an item or recipe in all four tabs and the floating `MaterialList` uses
  `Agio.Kit.ShowItemTooltip` / `Agio.Kit.HideItemTooltip`. The recipe rows of Recetas and the queue lines of its aside use
  `Agio.Kit.ShowCraftableItemTooltip(owner, item, max)` with the Max the row shows (cached per render, and per refresh for the
  queue lines), so the tooltip says how many can be crafted from the bags; a recipe with no crafted item (an enchant) shows its
  own spell. Pooled frames always show the item of the row or line they hold now.
- **No `Nuevo` or `Experimental` labels:** every crafting profession is offered in the picker, and the module carries no
  experimental badge.
- **Guided tours (`UI/Tours/Professions.lua`):** four tours (`recipes`, `materials`, `missing`, `alts`) plus `matlist`,
  with 4 to 6 steps each (titles up to 3 words, one sentence up to 110 characters in es and en).

## 4. Recipes (`UI/Advisor.lua`, `UI/RecipesTable.lua`)

- First row, left to right: the shared item search (`Widgets.SearchBox`, with the shared placeholder and tooltip), the
  **Filtros** button, **Buscar recetas que faltan**, and the refresh icon (`adv_reload`, which clears the overlay cache
  and forces a refresh). The profession picker sits in the header subtitle line. Minimum is selected by default for
  `profHubPriceMode` and survives reloads; a change on the configuration page updates the open advisor. The scope,
  presets, search and refresh are session-only.
- Profession picker: lists the character's professions that have recipes, from `GetProfessions` / `GetProfessionInfo`
  (every position: their order depends on the client, and in WoW: Forever the third is First Aid; archaeology, skill line 794,
  is not offered). The open profession is selected. Its list (`UI/ProfessionMenu.lua`) is made of secure buttons, because
  `C_TradeSkillUI.OpenTradeSkill` is protected: a click casts the profession's own spell (read as the game's tabs do, from
  `GetProfessionInfo` and `C_SpellBook`), and the window then follows the trade skill events. A profession whose spell opens no
  recipe list (fishing) is not in the list. The menu hangs from `UIParent` and is placed by coordinates, so Agio's window never
  becomes protected; it closes when combat starts, and in combat, or with nothing to choose, a toast says so
  (`adv_prof_switch_unavailable`). A
  change of profession clears the expansion and any undo toast.
- Search uses `Agio.ItemMatch` wide match (`;` and `,` separate searches; case and accents are ignored). The **Filtros** menu combines
  **Mostrar** (`Con ganancia`, `Con materiales en bolsas`, `Solo favoritas`, `Solo vendibles`), **Recetas**
  (`Conocidas` / `Todas`), **Precio** (`Mínimo` / `Mercado`), and **Ignoradas** (`Ver ignoradas (N)`, `Restaurar todas`).
- A click on a row expands or collapses its materials, sub-recipes, summary total line and inline **Buscar materiales (N)**
  button; one recipe is expanded at a time.
- List: panel `panel` + `column_header` + inset scrollable viewport, columns from the saved `profColumns` /
  `profColumnOrder` / `profColumnAlign` layout: **Recipe | Cost | Sale | Profit | %MKT | Demand** plus pinned **IN QUEUE**
  on the right (`-`, typed number 0..999, `+`, **Max N**), sorted by profit (with favorites first when not viewing ignored
  recipes). A recipe row shows its icon, name, cost, sale, signed profit (green, red or `—`), `%MKT` (green at 110 % or
  more, red at 80 % or less, `—` when missing) and sales per day. A click expands the flattened material lines (name x
  qty, cost, source Craft, NPC or AH, sub-recipes indented) and a total row with **Buscar materiales (N)**. Rows build in
  slices across frames (section 3a); refreshes coalesce and skip unchanged signatures younger than 20 s; virtualised pool with
  the shared slim scroll bar.
- Live refresh: `FULL_SCAN_FINISHED`, `PRICE_HISTORY_CHANGED`, `COMMODITY_SEARCH_RESULTS_UPDATED` and
  `ITEM_SEARCH_RESULTS_UPDATED` debounce over 0.3 s and force a rebuild while shown. `BAG_UPDATE_DELAYED` and `BAG_UPDATE`
  invalidate the `MaxCrafts` cache and re-render while shown. `CONFIG_CHANGED` on any `profHub*` key invalidates the
  signature and refreshes. Opening or closing the Auction House rebuilds the rows at once because the Auto cut changes.
  `profColumns`, `profColumnOrder` and `profColumnAlign` changes relayout immediately. `TRADE_SKILL_LIST_UPDATE` refreshes
  the rows while the window is shown.
- Row tooltip `TooltipNetLine(row)`: for an auction sale it adds the net at Blackwater (15 %) using
  `Agio.Money.CutPctFor("neutral")`.
- Recipe row icon: the item's icon when the recipe makes an item. A recipe with no product (an enchant) shows its own icon,
  read from `C_TradeSkillUI.GetRecipeInfo` (`icon` of the row from `AdvisorModel.BuildRow`). The question-mark icon is shown
  only when the game gives neither. The queue aside follows the same rule (see the queue entry `icon` in section 5).

## 4b. Missing recipes (`UI/UnknownTab.lua`, "Recetas que faltan")

- The section lists only the recipes of the open profession that the character has not learned and that a tradeable item
  teaches, that is, the recipes sold on the Auction House. A trainer's recipe or a bound one (no tradeable teaching item) is
  never listed: the build skips it before it asks the client for its info (`AdvisorModel.StartUnknownBuild`).
- One row per listed recipe: its recipe icon, name, skill, source (the client's source text, or a plain dash `—` when the client
  gives none), the price of its teaching item and the search of the recipe. The icon shows the tooltip of the crafted item, or the
  recipe's own spell tooltip when nothing is crafted (enchants).
- Columns (es / en): `RECETA` / `RECIPE`, `NIVEL` / `LEVEL`, `ORIGEN` / `SOURCE`, `PRECIO` / `PRICE`. Every column fits the list's
  width, with no horizontal scroll: the name takes the rest and is cut with an ellipsis, the source is cut before the price, and the
  row action goes first when the name would be too narrow.
- A notice sits above the list, with the blue edge (`unk_list_note`): es "Solo se muestran recetas que se venden en la subasta.
  Pulsa Buscar para verlas ahí.", en "Only recipes sold on the Auction House are shown. Click Search to see them there.". It grows
  to a second line when needed, never cut. It never mentions buying: this section only searches.
- The search box (`Buscar (separa con ;)` / `Search (separate with ;)`) takes the whole width. There is no source filter (no
  Filtros button) and no bound or not-tradeable text: every listed recipe sells on the Auction House.
- A recipe's price is that of its teaching item: the cheapest item with a known price, else the lowest id. A recipe whose teaching
  item has no known price stays listed, with a dash `—` as its price.
- The subtitle counts the listed recipes with the Recetas text (`%d recetas` / `%d recipes`). The footer status and every count
  shown for missing recipes use the same list.
- **Buscar receta en subasta** (on a row and in the side card) and **Buscar todas en subasta** (section header) only search: they
  send the teaching item (or each teaching item, once) to the Auction House reagent search (`PROFESSION_REAGENTS_SEARCH`). None of
  them starts a purchase or opens a purchase confirmation. With the Auction House closed the section says `Abre la casa de subastas
  para buscar en ella.` (en: "Open the Auction House to search it.").
- Empty states: with no profession open the list says `Abre una profesión para ver sus recetas que faltan.`; with a profession open
  but no recipe of the list sold on the Auction House it says `Ninguna receta de la lista se vende en la subasta.` (en: "No recipe
  in the list is sold on the Auction House."), and Buscar todas en subasta says the same.
- The side card shows the recipe's icon and name, the profession and skill, the source, the price and the search button. It has no
  buying note; it ends at the button.
- The list is built in slices of a time budget (`AdvisorModel.StartUnknownBuild`, then `StepUnknownBuild` once per frame), so a
  profession with many recipes never freezes the game. Selecting another section cancels the build. The result is kept while the
  profession, the character and its unlearned recipes are unchanged; a live price reprices only the rows whose teaching item moved.
  There is no craft tree here: the gain and the payback are not shown.

## 5. Craft queue (`UI/QueueAside.lua` and `Core/CraftQueue.lua`)

- Queue storage (D23): per character in `Agio.db.profQueue[<character key>]` (saved state key `profQueue`, declared in
  `Core/ConfigSchema.lua`) as an ordered list of `{ recipeID = number, count = number, icon? }`, one entry per recipe. `icon`
  is optional: it is stored for a recipe with no output item (an enchant), as the recipe's own icon read when the recipe is
  added, and it is left out when the recipe makes an item.
  `CraftQueue` API: `GetQueue`, `GetNext`, `RecipeCount`, `TotalCount`, `Add(recipeID, count)`, `Remove(recipeID, count)`,
  `SetCount(recipeID, count)`, `Clear`, `CraftNext(queue)`, `ConfirmCraft()`, `GetCraftAll(queue)`, `CraftAll(queue)` and
  `IsCraftAllBusy()`. Every mutation emits
  `PROFESSIONS_QUEUE_CHANGED` (with `{ reason, recipeID }`) so the queue aside, Materials and the Material list follow live.
- Count limit: one recipe holds at most `CraftQueue.MAX_COUNT` = 999 crafts, whatever the materials in the bags are. `Add` and
  `SetCount` stop at 999, and a saved count above it is brought down to 999 when the queue is read. The queue cell's Max is the
  bags' count, which is never above 999.
- Without a current character key nothing is written: `Add`, `Remove`, `SetCount`, `Clear`, `SetMaterialChecked` and
  `CraftNext` refuse, log a warning and store nothing under a guessed key. Reads see an empty queue.
- The **IN QUEUE** column lives pinned on the right of the Recipes table (`UI/RecipesTable.lua`). Each row has minus
  (disabled when the recipe is not queued), an editable number (`0..999`, saving on Enter or focus loss and restoring on
  Escape), plus, and **Max N** (`adv_max_btn`, always visible). Max fills the count with `AdvisorModel.MaxCrafts`: the
  maximum crafts the materials **in the player's bags** can pay for, crafting sub-recipes from their own reagents when the
  sub-item is not in the bags; it never buys from the Auction House or an NPC.
- Aside (`UI/QueueAside.lua`, shown alongside Recipes): the queue entries `name xq` with their signed profit, the total
  cost and the total profit, calculation settings card pinned at the bottom, and:
  - Primary **Craft Next** (`adv_craft_next`). Its click calls `CraftQueue.CraftNext(queue)` directly, from the hardware
    click, one craft per click, with the profession window open. `CraftNext` reads `C_TradeSkillUI.GetRecipeRequirements` only to
    log it: when one requirement reports not met, every requirement is logged (`prof.craftnext`, event `requirement`, with its
    name, type and met flag as the client gives them). No requirement blocks the craft and no toast names one: the client's met
    flag for a station is not verified, so the client's own answer to the craft is the feedback. It calls
    `C_TradeSkillUI.CraftRecipe(recipeID, 1)`. When every requirement is met it toasts that the craft was **sent**
    (`queue_craft_sent`, or `queue_craft_sent_done` for the last one); when one is not met it shows no sent notice, because
    that notice would promise a craft the client may refuse, and the game shows its own error. The queue entry is not changed yet.
    Craft Next refuses with `busy` while a Craft all batch is pending (its toast is `queue_craft_busy`).
  - A sent normal craft stays pending until its result or until it is dropped: when its cast fails or is interrupted (matched
    by castGUID, then by the recipe's spell id), or when no cast of it has started within 2 s of being sent and the player is
    not casting. That check runs on the next Craft Next click and before a craft result is taken. A cast that has started is
    never dropped by time, however long it lasts.
  - The queue entry goes down when the client finishes the cast of the recipe: `UNIT_SPELLCAST_SUCCEEDED` for `player`, whose spell
    id is the recipe id (`CraftQueue.OnSpellcastSucceeded`). A pending enchant is confirmed first (by its castGUID), then the
    oldest pending craft of that recipe (`CraftQueue.ConfirmCraft(recipeID)`), and a queued recipe with nothing pending was
    crafted from the game's own window: it takes one off too (owner decision). A castGUID counts once, and a hidden (secret)
    spell id is never compared. `TRADE_SKILL_ITEM_CRAFTED_RESULT` takes nothing off, because this client does not send it for every
    craft: its shape (argument count and Lua types, no values) is logged at debug (`craft.result.shape`). Before a craft is
    confirmed, the stale pending crafts are dropped (see above). The queue change refreshes the queue, the Materials section and
    the floating Material list, so all of them go down together.
  - Refusals the player sees as a toast: no current character (`queue_no_character`), a craft call that fails or a missing
    craft API (`queue_craft_refused`). An empty queue shows `queue_empty`.
  - Craft Next's tooltip names the next recipe (`queue_next_note`: the next recipe, and that each click crafts one item with the materials in the bags). No note is drawn under the buttons for a plain craft.
    The note (`queue_enchant_target_mismatch`, or `queue_enchant_will_replace` / `queue_enchant_will_replace_unknown`) is drawn only for the two warnings; on a mismatch the Craft Next tooltip is the mismatch text and the button is disabled.
  - Primary **Craft all** (`queue_craft_all`: **Fabricar todos (N)** / **Craft all (N)**), above the enchant slot and Craft Next,
    which becomes the secondary button. It is hidden while the first recipe of the queue is an enchant (owner decision): each
    enchant needs its own click and its target. Its row is a 28 px button with a 36 px step, so a plain craft's block ends no lower than before (the note it replaces took at least 36 px). N and the recipe come from `CraftQueue.GetCraftAll(queue)`: the first entry of the queue,
    in order, that is not an enchant and whose count is above 0, with `n = min(count, AdvisorModel.MaxCraftsDirect(recipeID))`.
    `MaxCraftsDirect` counts only the direct reagents in the bags, summed per item; a sub-recipe is not counted, because the client
    cannot craft it within the same call. A reagent with no valid item id or quantity is skipped, and the result is 0 when none
    is valid. With nothing to make the label is **Fabricar todos** / **Craft all** (`queue_craft_all_none`) and the button is
    disabled at 0.45 alpha, its tooltip `queue_craft_all_none_tip`. It is also disabled while `CraftQueue.IsCraftAllBusy()` (a
    craft is pending, single or batch, or the player is casting), with the tooltip `queue_craft_busy`. Enabled, its tooltip
    names the craft (`queue_craft_all_tip`: "Fabrica %d × %s: el máximo que permiten tus bolsas, sin pasar de lo que hay en la
    cola."). The text, the state and the tooltip are read on every refresh, so they follow the bags and the queue.
  - The click calls `CraftQueue.CraftAll(queue)` once: one `C_TradeSkillUI.CraftRecipe(recipeID, n)`, from the hardware click
    only. No timer, event or hook sends a craft. Its refusals are toasts: `no_materials` (`queue_craft_all_none_tip`), `busy`
    (`queue_craft_busy`), `empty` (`queue_empty`), `no_character` (`queue_no_character`), and `send_failed` or `no_api`
    (`queue_craft_refused`). A sent batch toasts `queue_craft_all_sent` ("Fabricando %d × %s." / "Crafting %d × %s."), and no
    toast when a requirement is unmet, as Craft Next does.
  - A batch is one pending entry `{ batch = true, left = n }` for the whole series. Each finished cast takes
    one off the queue entry (never below 0: a recipe removed meanwhile changes nothing, and the batch goes on) and `left` goes
    down by one; the entry leaves with its last result. Each craft of the series has its own castGUID. A cast that starts while
    the bound cast's result is still owed takes the binding, and that result is counted as owed. The result of a cast clears the
    binding only when that cast is the one that finished; a cleared binding binds the next cast again, and the 2 s rule applies
    between casts. Both orders of the cast and the result events give the same count.
  - A failed or interrupted current cast drops the batch: the crafts that did not start stay in the queue. Results still owed by
    casts that finished are still counted, for up to 10 s; a later one is not counted.
  - A batch with no cast within 2 s of its last cast or result, while the player is not casting, is dropped as stale, so a
    craft the client refused never keeps the button disabled. Every craft sent and every batch activity schedules one refresh
    2.5 s later (`busy_check`). That refresh only re-reads the state; it sends nothing.
  - Every change of the batch emits `PROFESSIONS_QUEUE_CHANGED` with a reason: `craft_sent`, `craft_all_start`,
    `craft_all_end`, `craft` (one taken off) or `busy_check`.
  - **Enchant target (enchanting recipes on an item):** `CraftQueue.IsEnchantRecipe(recipeID)` separates enchants applied to an
    item (`recipeType == 3`, or `isEnchantingRecipe` with no output item) from enchanting recipes that create an item (rod,
    oil, wand), which stay normal crafts. When the next queued recipe is an enchant on an item:
    - The aside shows an **enchant target** slot above the action button, and the button says **Encantar siguiente** /
      **Enchant next**.
    - Empty slot: text `Objetivo: elige con el ratón` / `Target: pick with the mouse`. Drop an item from the cursor on it, or
      left-click to open the menu of matching items grouped under **Equipado** / **Equipped** and **Bolsas** / **Bags** (all
      carried bags included). Each entry shows icon, quality-coloured name and current enchant when known.
    - Candidate lookup uses `C_TradeSkillUI.IsEnchantTargetValid(recipeID, itemGUID)` across every equipped slot and carried
      bag (`Agio.Client.LastBagIndex`), plus `GetEnchantItems(recipeID)` without duplicates. Only when `IsEnchantTargetValid`
      is missing does the addon fall back to whole-word slot matching on the recipe name (offering only equippable
      `INVTYPE` items when nothing can be inferred). The menu list and pre-cast validation share the same check. Current
      enchant names come from tooltip data (`C_TooltipInfo`), else `"Encantado"` / `"Enchanted"` (never a raw ID number).
    - Right-click or the `×` button clears the target. Filled slot: icon, name and item tooltip. When the fixed target already
      has an enchant, the slot and its tooltip warn before the click that it will be replaced (naming the current enchant
      when readable).
    - The target lives for the current character and session only (no `SavedVariables`), identified by item GUID so moving it
      in the bags keeps it. If it disappears, it is cleared with a notice. Bag/gear events only emit a refresh when this
      character has a target and its place, link or existence changed. If the next recipe does not fit the target, the
      target stays, the mismatch is shown, and the action button is disabled with the reason in its tooltip.
    - Casting: with a valid target and `C_TradeSkillUI.CraftEnchant` + `ItemLocation`, calls
      `CraftEnchant(recipeID, 1, nil, itemLocation)` (one cast per hardware click). Without a target (or without that API),
      calls `CraftRecipe(recipeID, 1)` so the cursor waits for an item, with the notice `Elige el objeto a encantar` /
      `Pick the item to enchant`. Only enchants are blocked in combat, while a cast is already waiting for a target, or
      while the same enchant is already being cast; normal recipes keep their previous behaviour.
    - Auto-replace on fixed target only: while a fixed-target enchant sent by Agio is pending, `REPLACE_TRADESKILL_ENCHANT`
      and `REPLACE_ENCHANT` are answered once via `C_Item.ReplaceTradeskillEnchant()` / `C_Item.ReplaceEnchant()` and the
      matching `StaticPopup` is hidden, provided the GUID still matches and the event arrives within a few seconds of the
      click, with a short notice naming the old and new enchants when readable. Cursor casts, `BIND_ENCHANT`,
      `ACTION_WILL_BIND_ITEM`, `TRADE_REPLACE_ENCHANT` and every other box are always left to the player.
    - Queue count: at most one pending enchant exists at a time. It binds its `castGUID` from `UNIT_SPELLCAST_SENT` /
      `UNIT_SPELLCAST_START` and matches `UNIT_SPELLCAST_SUCCEEDED` / `FAILED` / `INTERRUPTED` by `castGUID` (by `spellID`
      only while no `castGUID` is known). A cursor-way pending enchant with no started cast and `SpellIsTargeting()` false
      is dropped as stale before a new send or confirmation. Normal recipes confirm by the
      recipe id of the same event; pending enchants and normal crafts never confirm each other.
    - Logs through `Agio.Log` record the cast way (`enchant_target`, `cursor`, `normal`), recipe ID, result and reason,
      with no character name.
  - "Material list" switches to the Materials section.
  - "Clear queue" asks for confirmation (`Theme.Dialog.Confirm`) and then clears the queue.
- Subtitle: the number of recipes and the total cost; footer status: the number of recipes in the queue. Empty aside: the
  queue is empty and the hint to add recipes from the list.

## 6. Materials (`UI/MaterialsTab.lua`)

- Rows aggregate the queue's craft trees with `AdvisorModel.GetQueueMaterials`: sub-recipes become `Craft` rows and the
  leaves are `AH` (auction) or `NPC` (vendor, `vendor` or `npc` source). The mapping follows the prototype:
  `craft -> Craft`, `ah -> AH`, `vendor` or `npc` -> `NPC`. Each row carries `need` (total for the queue), `have` (units
  taken from the logged-in character's bags only, never more than `need`, from one shared stock in queue order so a unit
  is never used twice between recipes or sources), and `buy = need - have`. Unknown bag counts (`nil`) count as `0`. An
  intermediate `Craft` already in the bags reduces its own children: only the missing quantity is expanded. A sub-recipe
  row or a row with `buy == 0` shows `-` cost; leaves show unit cost times `buy`. Rows are sorted by cost descending and
  then id; total purchase money sums the leaf costs (using `buy` only). The craft tree comes from the cached session row
  (`AdvisorModel.BuildRow` keeps `row.tree`), from the live schematic or, when the profession window is closed, from the
  generated `Agio.PROF_DB` fallback inside `CraftProfit.ExtractSchematic` and its output lookup.
- The section has no aside. Top row: **Detach** (`mat_detach`, tooltip `mat_detach_tip`) opens the floating Material list.
  Filter row: source multi-chips `AH`, `NPC`, `Craft` (all on by default, session state) and the right-aligned total
  purchase money (cost of what is left to buy). Table columns: **MATERIAL | SOURCE | NEEDED | IN BAGS | TO BUY | COST |
  action**, with **TO BUY** emphasised, the source label in its palette colour, `×need`, `have`, `×buy` (or `Complete`
  when `buy == 0`), cost or `-`, and a search button only on AH rows with `buy > 0`.
- The action column is as wide as its Search button: its width is the `mat_search` label measured with `Theme.MeasureText`
  plus the button's padding, and never less than 64 px. It is measured again when the text size changes
  (`Theme.Text.OnFontsChanged`), and the material name takes the room that is left, so the Search button never covers the cost.
- A row click or the search button sends `buy` to the Auction House via `PROFESSION_REAGENTS_SEARCH` with a
  single-reagent payload `{ recipeID = 0, name, reagents = { { itemID, itemKey, name, qty } } }`. Rows with `buy == 0`
  have no search button and clicking them searches nothing. `AHFrame` handles it or refuses it with its toast when the
  Auction House is closed.
- Units bought at the Auction House through Agio that wait in the mailbox count as covered: `AH_BUY_COMPLETED` adds them to
  `Agio.db.profBought[<character key>][<itemID>]` (`{ n, at, bag }`), and they come off when they reach the bags while the mailbox
  is open (or 3 s after it closes), so they are never counted twice. A record older than 30 days no longer counts. The rows carry them as `mail`,
  `buy` is what neither the bags nor the mailbox cover, and a row covered with mail reads `In mail` instead of `Complete`. They never
  count for what can be crafted now (Max, Craft all).
- The tab follows bag changes live via `Agio.Inventory.Subscribe`, coalesced into one refresh per burst, only while shown.
- Subtitle: the number of material rows for the queue (purchase leaves). Empty states: the queue is empty and the hint to
  add recipes in the Craft queue section, or no material for the source selected when the source filter hides every row.
- Item names: placeholder values (`"?"`, `"..."`, `"…"`, `"Objeto #<id>"`) are never frozen in queue materials, and
  `Advisor`, `MaterialsTab` and `MaterialList` listen to `ITEM_INFO_LOADED` and `GET_ITEM_INFO_RECEIVED` (debounced) to
  re-render material names once the client loads them.

## 7. Material list (`UI/MaterialList.lua`, floating window `matlist`)

- Built on `Theme.Window.Create` with key `matlist`, frame `AgioMaterialListFrame`, 220 px wide (210 to 360), remembered under
  `windowLayout.matlistCompact`. The player sets the width; the height follows the rows, with the top edge fixed, and more than 14
  lines scroll. It has no navigation: a 28 px title bar "Materials" with the search, help and close buttons, the rows, and a 24 px
  footer.
- The magnifier of the title bar (`matlist_search_all`) searches at the Auction House everything left to buy there, in one
  `PROFESSION_REAGENTS_SEARCH`: the AH rows with `buy > 0` that are not marked as bought. It is dimmed while there is none, and with
  the Auction House closed a toast says so.
- A materials search leaves the Buy tab ready to buy: each item it lists carries the units asked for (`wantedQty`), and selecting it
  sets the unit to **Cantidad** and the field to that number (never more than the units on sale). A purchase lowers it.
- Escape does not close it.
- It stays open when Blizzard's profession window closes (`TRADE_SKILL_CLOSE` closes only the Advisor). It follows the
  queue live through `PROFESSIONS_QUEUE_CHANGED` (crafts, purchases and collected mail) and bag changes live through
  `Agio.Inventory.Subscribe` (one refresh per burst, only while shown), and exposes `Agio.UI.MaterialList.Open`, `Close`,
  `Refresh`, `IsShown`, `SearchAll`, `GetRows`.
- Rows are the same `need`/`have`/`mail`/`buy` material rows as Materials, with no source filter, 20 px each: item icon, name (two
  lines when it does not fit, never cut), `×buy` and a search icon only for AH rows with `buy > 0` (searching `buy`, never
  `need`, with a single-reagent `PROFESSION_REAGENTS_SEARCH` payload). A row covered by the mailbox shows the units that wait and
  an envelope in the warning colour. The complete rows are behind one line, `Complete: N`; a click on it shows or hides them.
- Hovering a row shows the item's tooltip with the source, `need`, `have`, the units in the mailbox and `buy`.
- A right click marks or unmarks a row as bought: it is dimmed and struck through. It is saved per character in
  `Agio.db.profMatChecked[<character key>]`, keyed by `"<itemID>|<source>"`; only checked rows are stored. The checked API is
  `GetChecked`, `IsMaterialChecked` and `SetMaterialChecked`.
- Footer: how many materials are left to buy (sub-crafts are not counted) and their total cost. Empty text: the craft queue is
  empty and the hint to add recipes in the Craft queue section of the Professions window.

## 8. Cooldowns (Alts) and character professions data (`UI/AltsTab.lua`, `Core/Characters.lua`, `Core/ProfessionCooldowns.lua`, `Core/PlayerSkills.lua`)

- The core registry record in `accountCharacters[<key>]` carries the current-shape professions data (no migrations):
  - `professions = { { slot, skillLine, name, skill, maxSkill }, ... }`
  - `professionsUpdatedAt = <epoch seconds>`
  - `cooldowns = { [skillLine] = { startedAt, readyAt, duration, recipeID?, name? } }`
  - `follow = boolean` (the "Follow" checkbox of the Alts section)
- `Agio.PlayerSkills.Professions()` reads `GetProfessions` / `GetProfessionInfo` (name, rank, max rank, skill line 7) and
  returns normalized `{ slot, skillLine, name, skill, maxSkill }` entries (`nil` without the client API or on a failed
  call). `Agio.Characters` captures them on login (`RegisterCurrent`, called by `PLAYER_LOGIN`,
  `PLAYER_ENTERING_WORLD`, `PLAYER_LEVEL_UP`, `PLAYER_LOGOUT`) and on `TRADE_SKILL_SHOW`; a failed or unavailable read
  keeps the saved list.
- **Profession cooldowns** (`Core/ProfessionCooldowns.lua`, `Agio.MODULES.ProfessionCooldowns`): on `TRADE_SKILL_SHOW` and
  `TRADE_SKILL_LIST_UPDATE`, `Capture()` reads the open profession and then each learned recipe of it with
  `C_TradeSkillUI.GetRecipeCooldown(recipeID)` (`cooldown` is the seconds left; a recipe that still has a spare charge,
  `charges > 0` with `maxCharges > 0`, does not count as cooling down). The open profession is matched by name to the
  saved professions (`OpenSkillLine`); a profession the character has not saved is never written. The cooldown still
  running longest is saved with `Characters.SetProfessionCooldown` (`startedAt`, `duration`, `readyAt`, `recipeID`); the
  same cooldown already stored is not written again. When no recipe is cooling down, the stored cooldown of that profession
  is cleared with `Characters.ClearProfessionCooldown`. A failing recipe read is logged by `Agio.SafeCall` and skipped.
  Only the open profession's skill line changes.
- Core read and write API for the Professions Alts section and Mail Alts: `Characters.GetProfessions(target)`,
  `GetProfessionData(target)`, `CaptureProfessions(target)`, `SetProfessionCooldown(target, skillLine, info)`,
  `ClearProfessionCooldown(target, skillLine)`, `GetProfessionCooldown(target, skillLine?, now?)`,
  `GetCooldownRemaining(target, skillLine?, now?)`, `GetFollow(target)`, `SetFollow(target, follow)`.
  `Characters.GetAll()` and `GetAlts()` include `professions`, `professionsUpdatedAt`, `cooldowns` and `follow` on their
  entries. Changes emit `Characters.PROFESSIONS_EVENT` (`CHARACTER_PROFESSIONS_UPDATED`).
- Alts section: characters with at least one profession, columns **CHARACTER** (class colour), **PROFESSION** (names),
  **SKILL** (bar and skill / maxSkill, 375 by default), **COOLDOWN** (`Ready` when ready, otherwise the remaining time in
  minutes or hours) and **FOLLOW** (square check box that writes the core `follow` flag). A row click selects the character.
  The aside shows the **READY** count (characters ready) and `N followed of M`, and the selected character's detail:
  class-coloured name, class and professions, skill bar, skill and cooldown. Empty states: no character with a profession,
  and the hint to click a character.

## 9. Pure model (`Core/AdvisorModel.lua`) and craft math (`Modules/CraftProfit.lua`)

- `PriceOptions()` reads `profHubMinDataAgeDays` (default 7) and `profHubAHFeePct` (default 0 = Auto). Auto is the live cut
  of the open house (`Agio.Money.CurrentCutPct()`: 15 % neutral, 5 % faction or closed); 5, 10 and 15 are a manual cut.
  There is no price-source preference: prices come only from `Agio.PriceEngine`.
- `RecipeIDs(showAll)` reads `C_TradeSkillUI.GetAllRecipeIDs` and, unless `showAll`, keeps `GetRecipeInfo(id).learned`.
  `MarketPct(itemID)` returns the rounded lowest or market percentage when both are positive. `Demand(itemID)` returns the
  positive `GetDemand`. `BuildRow(recipeID, opts)` calls `CraftProfit.BuildCraftTree` (max depth 3) and returns
  `{ recipeID, name, outputItemID, outputQty, icon, cost, sale, saleChannel, profit, complete, perDay, mktPct, lines, tree }`
  (`icon` is the recipe's own icon when the tree has no output item, else nil);
  the row and its tree are cached for the session (`GetCachedRow`). `Flatten(tree)` builds the display lines;
  `SortRows(rows)` puts complete rows first by profit descending, and incomplete rows last by name.
- `MaxCrafts(recipeID, opts)` is the most crafts the bags allow, sub-recipes included. `MaxCraftsDirect(recipeID, opts)` is the
  same tree lookup (a shared helper) restricted to the direct reagents: the least of `BagCount(item) // quantity`, the
  quantities of one item summed, capped at 999, and 0 when no reagent is valid. It is what Craft all uses (section 5).
- `GetQueueMaterials(queue, opts, getRow)` aggregates the queue trees into `leaves`, `crafts`, `rows`, `totalCost` and
  `leavesCount`; each row has `id` or `itemID`, `name`, `source` or `src` (AH, NPC, Craft), `sourceKey` (ah, npc, craft),
  `need`, `have`, `buy`, `qty` or `n` (kept as `need` for callers reading the raw queue total), `cost` (leaves, based on
  `buy` only), `unitCost` (leaves) and `key` (`"<itemID>|<source>"`). One shared bag stock of the logged-in character is
  consumed in queue order; unknown bag counts (`nil`) count as `0`. Intermediate sub-recipes only expand their missing
  quantity into children. This is the one source for Materials and the Material list, including when the profession window
  is closed (PROF_DB fallback).
- `CraftProfit.ExtractSchematic` normalizes `GetRecipeSchematic` and falls back to the generated `Agio.PROF_DB` recipe data
  (normalized through `CraftMath.NormalizeRecipe`) when the live API is absent or does not answer. The default sub-recipe
  lookup uses the live output index first and then `Agio.PROF_DB` (`ProfDbFindRecipeByOutput`).
- `EvaluateRecipe(recipeID, schematic, opts)` prices each reagent (market, or a cheaper NPC vendor), computes
  `craftCost`, `outputValue`, `netRevenue` and `profit`; `complete` requires a product sale price and every reagent
  priced. `BuildCraftTree(recipeID, opts)` recursively resolves sub-recipes with a cycle guard and picks the cheaper source
  between buying and crafting (`bestSource = craft | vendor | ah`). `FormatProfit` and `FormatTreeLines` serve the overlay.
  Prices come from `Core/HubPrices.lua`, which takes `Agio.Money.CurrentCutPct()` when no cut is given.
- **Rows follow the open house**: the advisor and overlay rebuild or clear when the Auction House opens or closes.

## 10. Blizzard profession window overlay and reagent search (`UI/ProfessionsOverlay.lua`)

- Hooks the native profession UI without replacing it: `hooksecurefunc(scrollBox, "Update", ...)` over
  `ProfessionsFrame.CraftingPage.RecipeList.ScrollBox` adds a right-aligned profit `FontString` to every recipe row (cache
  TTL 3 s); `hooksecurefunc(schematicForm, "Init", ...)` (plus `UpdateDetailsStats` and `UpdateAllSlotAllocations` when
  present) keeps the selected recipe in sync, places a compact profit badge beside the recipe title (above the title when a
  long recipe name would reach the right-side header controls, never covering game text or controls), and keeps the
  materials search button in the lower-right margin (visible only while the Auction House is open).
- Hovering or focusing the title profit badge shows a tooltip (`Theme.Tooltip.ShowLines`) with the breakdown: recipe name,
  cost, sale, AH fee (for auction sales), profit and up to 6 recursive sub-recipe lines (`CraftProfit.FormatTreeLines`).
  The badge and its cached breakdown update live on recipe changes, quality changes, `Agio.PriceFeed` updates,
  `CONFIG_CHANGED` for `profHub*` preferences, and Auction House open/close, and skip work while `ProfessionsFrame` is
  hidden.
- Item tooltips across Professions rows can pass `craftable = N` to `Agio.Kit.ShowItemTooltip` (or call
  `Agio.Kit.ShowCraftableItemTooltip(owner, item, count)`) to append the line "Fabricables con tus bolsas" / "Craftable
  with your bags" with `%d u.`.
- Shift or Alt click on a recipe row and the materials search button emit the reagent search for that recipe
  (`OnRecipeRowClick -> EmitReagentsSearch`). With the Auction House closed the search is parked (`pendingSearch`) and a
  toast asks the player to open the Auction House; `AUCTION_HOUSE_SHOW` flushes it and `AUCTION_HOUSE_CLOSED` drops it.
  Weak-key tables and scripts on Blizzard buttons only.
- Shared event `PROFESSION_REAGENTS_SEARCH`: payload `{ recipeID, name, reagents = { { itemID, itemKey, name, qty } } }`.
  `Agio_AH` owns the rest: `AHFrame` forwards it to `BuyView:SearchReagents` while our AH window is shown (refusing with its
  toast when closed); `BuyQueries` builds the queue (every reagent with a positive item ID, payload order), lists every
  reagent, searches by `Bridge.MakeItemKey(id, 0, 0)` and advances on item or commodity result events with an `awaiting`
  flag and a 1.5 s timeout. A single reagent opens automatically; a closed-AH payload is parked and replayed on the next Buy
  refresh; the search is cancelled when the view hides.

## 11. Preferences and state

The Professions page of the configuration window is built from `Core/HubSettings.lua` (`Agio.UI.HubSettings.SECTIONS`):

| Section              | Setting (key)                                                                   | Kind                |
| -------------------- | ------------------------------------------------------------------------------- | ------------------- |
| Quantities and costs | AH cut % (`profHubAHFeePct`, Auto / 5 % / 10 % / 15 %; Auto = `0`, the default) | segmented control   |
| Quantities and costs | Max data age in days (`profHubMinDataAgeDays`, 1 / 3 / 7 / 14 / 30)             | cycle               |
| Quantities and costs | Advisor price mode (`profHubPriceMode`, Market / Minimum; Minimum default)      | segmented control   |
| Window               | Open with the profession (`profHubOpenWithProfession`, off by default)                    | toggle              |
| Window               | Reset size and position (`windowLayout.profAdvisor`)                            | action              |
| Columns              | Advisor columns (`profColumns`, `profColumnOrder`, `profColumnAlign`)           | shared column block |

- Session-only working controls: the search query, the known / all recipes scope, the filter presets, the expanded
  recipe, the selected recipe, the scroll offset, the source chips of Materials, the selected character in Cooldowns and the
  overlay cache. The advisor price mode is saved (`profHubPriceMode`).
- Saved state (current shape only, no migrations): `profQueue[<character key>]` (queue entries `{ recipeID, count }`),
  `profMatChecked[<character key>]` (`"<itemID>|<source>" -> true` for bought rows), `windowLayout.profAdvisor` and
  `windowLayout.matlist` (window position and size). Both `profQueue` and `profMatChecked` are declared as state keys in
  `Core/ConfigSchema.lua`. The character professions data listed in section 8 lives in the core `accountCharacters` records
  (`professions`, `professionsUpdatedAt`, `cooldowns`, `follow`).
- No slash command opens the Advisor, and a profession event opens it only with `profHubOpenWithProfession` on. Otherwise only the minimap menu entry for the professions and
  the profession icon on the game's window (section 3b) open it.

## 12. Verification

- `luajit scripts/check.lua`: all runtime TOCs parse.
- `luajit tests/run.lua`, Professions tests:
  - `tests/prof_queue.lua`: missing tools with the client's text, one craft sent per click, the count going down only when
    the client finishes the cast (sent by Agio or by the game's window, never twice), purchases that wait in the mailbox, refusals without a character key, the
    queue mutations and notifications, checked materials per character, and the "sent" and "finished" toasts.
  - `tests/prof_characters.lua`: the core character professions capture and tracking, and the profession cooldown capture
    from a stubbed trade skill window (longest running cooldown, spare charges, clearing, failing reads, no guessed
    profession).
  - `tests/advisor_shell.lua`, `advisor_title_bar.lua`, `advisor_features.lua`, `advisor_ganancia.lua`,
    `prof_cut_auto.lua`, `prof_tabs.lua`: the Professions window and its sections.
- `luajit scripts/ui_smoke.lua`: checks that the profession event does not open the Professions window, opens it from its
  minimap entry, checks its title bar and Escape behaviour, the four sections, the Professions configuration page and every `prof` text in es and en.
- In-game checklist: open a profession (the Advisor docks right), switch the four sections, use the known / all recipes
  scope, expand a recipe or sub-recipe, add recipes to the Craft queue, click Craft Next with and without tools (the toast
  says the craft was sent; the count goes down when the craft finishes), check the Materials rows and sources and Detach,
  tick and search rows in the floating Material list (also after closing the profession), check that a cooldown read on a
  profession window appears in the Cooldowns section, and test the overlay profit labels, craft summary and shift-click reagent
  search with the AH open and closed.

## 13. Disenchant window (`UI/DisenchantWindow.lua`, `UI/DisenchantButton.lua`, `Core/DisenchantPlanner.lua`, `Core/DisenchantGate.lua`, #203)

**The rule above all others: a click never acts on an item that the player did not see as the next one, in any order of
events.** When a rule below leaves a doubt, the button stays off.

Opened with `/ag disenchant` (registered through `Agio_Professions` in `Agio.Modules.Register`). With the window closed it
registers no bag, loot, lock, cast, equipment or combat events and allocates no frame or planner state at login beyond the
slash command. The command with the window already open only raises it: the session stays.

- **Layout (two blocks, as in Professions):** a `Theme.Window.Create` shell (`disenchant`, layout key `disenchant`, frame
  `AgioDisenchantFrame`, size 920×540, min 760×540, max 1300×860; a smaller saved size is raised when the window opens).
  - Left block: title (**Desencantar** / **Disenchant**), subtitle with the count of profitable items, a grid of bag slots
    with columns **OBJECT**, **AUCTION**, **VALUE**, **DIFFERENCE**, a chevron and an icon-only hide button
    (`Agio.Kit.CreateIgnoreButton`), and a footer note explaining the default exclusions. There are no action buttons in
    the rows. The next item is highlighted. The columns of money are never narrower than their header or their widest
    amount, at any text size; the name takes the rest and is cut with an ellipsis. The grid draws what fits in its box and
    scrolls with the mouse wheel and the slim scroll bar, so nothing leaves the box at any size.
  - **Materials of an item (decided by the owner, 2026-12-31):** a click on a row opens a block under it, which pushes the
    rows below down; a second click closes it, and only one row is open at a time. The block has one line for each material
    the item can give, the highest chance first: icon (with the item tooltip), name in its quality colour, amount (`1–2`) and
    chance (`75 %`, a whole percentage, `<1 %` below one). No headings, totals or prices. The chances are those of
    `Agio.Disenchant.ExpectedMaterials`. The shared `chevron_down` icon of the sort menus says that the row opens and is
    `chevron_up` while it is open; an item with no known materials has no chevron and does not open.
  - The click on a row only opens the block: it never disenchants, and the next item, the secure button and its place stay as
    they are. The hide icon keeps its own click. The open block follows its item (`DisenchantGate.Identity`) through every
    read and sort, and closes when the item leaves the list or the window closes.
  - The scroll counts rows and material lines: its end shows the last one whole, and opening a row near the bottom scrolls
    just enough to show its block whole.
  - The note has a second line with how many items were left out because they are soulbound, locked by a bag addon, or have
    no auction price; it shows only when one of the three is not 0.
  - **Hidden items:** while there are hidden items, the header has the eye-off icon over the hide icons, as in Top sellers. It
    changes the grid to the hidden items, each with the restore icon; the open eye goes back. Restoring the last one goes
    back by itself. The next item and its button do not change meanwhile.
  - Right aside: **NEXT** block with the item icon and name, AH value, expected materials value, net gain, expected
    material summary (e.g. `1–2 Essence`), the single secure button **Disenchant next** / **Desencantar siguiente**, and a
    one-line note (`One click per item in the list.` or the active blocked reason). Below it, **WHOLE LIST** totals
    (items, expected materials value, total gain), and **SESSION** materials obtained during the current open session with
    quantities and market value once at least one disenchant records materials. Three materials and their total fit at the
    smallest height with the default text size. When they do not fit (more materials, larger text, a longer note), one line
    counts the rest with its value (`2 more materials`); with room for only one or two lines, the materials are only counted
    (`5 materials`), and with no room the session is not drawn. Nothing runs over the footer.
  - Window footer: `<N> items · <M> hidden`, with `1 item` and `1 hidden` in the singular.
- **Reused core pieces:** `Agio.ItemCatalog.IsDisenchantable`, `Agio.Disenchant.Describe`,
  `Agio.Disenchant.ExpectedMaterials` (reuses the reference and measured tables), `Agio.DisenchantLearning` (emits optional
  `quantities, itemId` on `DISENCHANT_RECORDED`), `Agio.PriceEngine` (market reference only), `Agio.PlayerSkills`
  (Enchanting skill line 333), `Agio.BagLock`, `Agio.Money`, `Agio.Theme` and `Agio.Kit`.
- **Default exclusions (safety):** items worth more at auction than in expected disenchant materials (`diff <= 0` or no
  value), items with no auction price (nothing says that the materials are worth more; variants are priced with `exact = true`,
  never from the plain item's blended row, items without a hyperlink are treated as no price, and plain items whose real item
  level differs from their base level or whose base level is not known yet are left out until loaded), epics (`quality == 4`), soulbound
  items (`isBound`; decided by the owner for this version, in one place: `Planner.LEAVE_OUT_SOULBOUND`), items that
  `Agio.BagLock.IsLocked` reports as locked (as in Sell and Mail; `BAG_LOCK_CHANGED` updates the open window), items
  belonging to a saved equipment set (`C_EquipmentSet`), and items hidden by the player (`Agio.db.disenchantHidden[itemID]`).
- **Saved sets that cannot be read:** the place of a set item is read with `EquipmentManager_GetLocationData` or with either
  shape of `EquipmentManager_UnpackLocation` (with or without `voidStorage`). When sets exist and a place cannot be read,
  the button is off with its reason (`sets_unreadable`).
- **Sorting:** highest gain (`deValue - ahValue`) first, then `deValue` descending, name ascending, bag and slot ascending.
  Each bag slot is its own entry so equal items are disenchanted one at a time. After them go the items that the game
  refused in this session, in the order of the refusals, and last the items above the player's Enchanting skill.
- **Items above the player's skill** stay in the list, dimmed, with the skill they need beside the name (under it when the name
  would keep less than 120 px), and are never the next one. They open their materials like the others. `low_skill` blocks
  only when no item has enough skill; the aside then shows the item that needs the least.
- **Target verification:** at the click, and on every new read, the planner verifies the exact bag slot against the planned
  target (`bag`, `slot`, `itemID`, `itemGUID`, `link`, `stackCount`, and not locked, by the client or by a bag addon). Any
  mismatch turns the button off, and the bags are read again after 1 s, so the wait ends by itself.
- **A new next item is seen first:** the button is off (`new_target`) until the item has been the next one on screen for 1 s.
  After a disenchant of this window, the item that was second in the list becomes the next one, and 0.3 s are enough.
- **From the click to its end** the button is off (`casting`): until the item leaves the bags, or the cast fails or is
  interrupted. Limits of time: 5 s for the cast to start, 10 s for it to end, 3 s for the item to leave the bags (this one
  waits while the loot is open).
- **The game refuses the item** (the cast fails before it starts, or never starts): one toast, and the item goes to the end
  of the list until the window closes, so the list goes on. An interrupted cast keeps the item as the next one.
- **Blocked states (each with its reason):** no Enchanting (`no_enchanting`), not enough Enchanting skill for any item
  (`low_skill`), cast in progress (`casting`), loot window open (`loot_open`), bags full (`bags_full`), sets that cannot be
  read (`sets_unreadable`), uncertain target (`target_uncertain`), a next item not seen yet (`new_target`), or empty list
  (`empty`). The reason is under the button and in its tooltip; a click on the button while it is off is silent.
- **Combat:** the window does not open in combat (the `theme.combat_blocked` toast, before anything is built). When combat
  starts (`PLAYER_REGEN_DISABLED`, sent before the lockdown) the button is cleared and the window closes, since a frame that
  holds a secure button cannot be hidden later. A close that the lockdown refuses ends at `PLAYER_REGEN_ENABLED`.
- **Secure action button (`UI/DisenchantButton.lua`):** `SecureActionButtonTemplate` with
  `RegisterForClicks("LeftButtonUp")`, `useOnKeyDown = false`, `type = "spell"`, `spell = 13262`, `target-bag` and
  `target-slot`. The client uses the bag slot only when the spell waits for an item, so a click with no spell to aim does
  nothing to the item. A click is refused, with a toast, while another spell waits for its target. The attributes are written
  only out of combat, and removed on the click, on every bag, lock, loot, cast or set event, and when the window closes.
  Assumption to confirm in the game: a second click, or a click with a merchant open, neither equips nor sells the item.
- **Work:** a burst of events in one frame clears the button at once and reads the bags once.
- **Sample data** (`SetDataSource`, only for `Agio_QA`) never writes the secure attributes: the button only looks ready.
- **Preferences and state:** `disenchantHidden` is stored as a state table (`Page.STATE`) in `Agio_Professions`'s schema.

## 14. Pending pieces

`Agio.PROF_DB` is not shipped in any TOC yet: `CraftProfit.ExtractSchematic`, `BuildCraftTree` and
`AdvisorModel.GetQueueMaterials` use it as the fallback when the profession window is closed, and otherwise return no data
(`?` placeholder or empty rows) until it is installed. `Agio.MODULES.InventoryModel` (`CostFor`) is used by
`CraftProfit.EvaluateRecipe` only when `opts.ownedSunk` is true and `opts.owned` is a table (no caller sets it).
`Agio.MODULES.DynamicLevelingPlanner` (`GetRecipeName`) is only used by `CraftProfit.EvaluateProfessionRecipe` (the name
falls back to `RecipeName`). `tests/core_api_refs.lua` lists the pending `Agio.PROF_DB.*` references.
