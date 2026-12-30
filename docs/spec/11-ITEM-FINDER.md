# 11 - Item Finder

The item finder (`addons/Agio/UI/ItemFinder.lua`) is a window titled "Buscar objeto" (en: "Find item") with one search box. It answers
one question: where the items the account owns are, by character and by source. It lists only owned items. It shows no
prices; the prices are in the Auction House (`docs/spec/03-AH-UI-AND-FLIP-RADAR.md`). Enter searches the selected item there, when the
Auction House is open at the auctioneer.

The counts come from `Agio.Inventory` (`docs/spec/01-CORE-API.md`, "Inventory contract") and the names from `Agio.ItemCatalog`.
The panel reads no client bag or bank API of its own.

## Opening and closing

- **Shortcut.** The binding `AGIO_ITEM_FINDER` (`addons/Agio/Bindings.xml`, Key Bindings category "Agio", name "Find item", es:
  "Buscar objeto") toggles the panel. The key is the preference `itemFinderKey` (default `CTRL-F`) and the switch is
  `itemFinderShortcut` (default on). Both are in the configuration window, page Quality of life, section ITEM FINDER (es: BUSCADOR
  DE OBJETOS); see `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`.
- **Minimap menu.** The first entry of the minimap menu, "Buscar objeto", toggles the panel. See `docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md`,
  "Minimap button and menu".
- **Combat.** The panel never opens in combat. A shortcut or menu press during combat shows the warn toast "The finder does not open in
  combat." When combat starts, an open panel closes.
- **Closing.** Escape closes it at once, whatever the search box holds. The close button of the title bar closes it too. Losing the
  focus does not close it: a click elsewhere leaves it open. The panel also closes when the shortcut or the menu toggles it again,
  and when its skin changes (`Theme.Windows`, key `item_finder`).
- **Enter.** Searches the selected row's item in the open Auction House and closes the finder (see "Auction House" below). With the
  Auction House closed, or with no row selected, Enter does nothing and the finder stays open.
- **Size and position.** A `Theme.Window.Create` window, 640 × 520 by default, resizable between
  520 × 380 and 960 × 800 (`Theme.Window.SIZES.finder`, the bounds of `design/DECISIONS.md`). Its position and size are kept in
  `windowLayout.finder`, like the other windows. It opens centred horizontally 15% of the screen height below the top until it is
  moved. The text follows the text size and the language.
- **Window content.** The list fills the window below the search box down to its bottom edge, and follows the window's size. The window keeps
  its size whatever the box holds.
- **Guided tour.** The Item Finder has a tour covering its search box and results list. It starts by itself once after the welcome is finished and can be run again from the title bar `?` button; see "Guided tour" in `01-CORE-API.md`.

## The shortcut

The shortcut is applied to the client's binding by the finder itself (`Finder.ApplyShortcut`). It runs at login and whenever
`itemFinderShortcut` or `itemFinderKey` changes. The client's binding changes are made out of combat only.

- **A key set in the game's Key Bindings wins at login.** When the shortcut is on and the client holds a key for `AGIO_ITEM_FINDER`
  that differs from `itemFinderKey`, that key is written to `itemFinderKey`. The binding is then left as it is.
- **Shortcut off.** The finder's binding is cleared.
- **Key free or already the finder's.** The finder sets its key, and the change is saved with `SaveBindings`.
- **Key used by another action.** The finder does not take it over. A warn toast says the key is already bound to another action.
- **In combat.** The change waits for `PLAYER_REGEN_ENABLED`; an info toast says so. The change is then applied at the end of combat.
- **Key capture.** In the configuration window, the **Change** button of "Finder key" captures the next combination of keys (with the
  modifiers Ctrl, Alt and Shift), as words such as `CTRL-SHIFT-F`. Escape cancels; a capture that gets no key ends after 8 seconds.
  WoW's reserved keys are refused first, with an error toast "CTRL-R ya lo usa WoW (Mostrar FPS). Elige otra tecla." (en: "CTRL-R
  is already used by WoW (Show FPS). Choose another key."): `CTRL-R` (Show FPS), `ENTER` (Chat) and `TAB` (Next target). A key
  another action of the client already holds is refused next: it is not saved, the previous key stays, and a warn toast names
  the key and the action. Either refusal is logged as `finder.key.refused`. Modifier keys alone are not taken.

## Contents

- **Search.** A query matches the folded name (case and accents ignored) as a substring of the names of the owned items. Typing is
  debounced (0.12 s): only the last keystroke of a burst rebuilds the results. The owned items are searched only when their name is
  stored in the catalog (`Agio.ItemCatalog`); the names of the owned items that are not stored are requested when the panel opens. An
  item name that is a placeholder (`Item #<id>`) or blank is never shown.
- **Empty box.** Lists every owned item, as the prototype's empty search does. The finder has no favourites list: the Auction House
  favourites do not feed it.
- **Owned section.** A header "LO TIENES · n" (en: "YOU HAVE · n") with the number of rows, always shown, then one row per owned item,
  in alphabetical order by name, with no row limit. A row shows the icon, the name, the names of the characters that hold units (in the order of the
  breakdown) and the total units on the account (`n u.`). No match shows "Ningún objeto coincide" (en: "No item matches").
- **Details.** The expanded row lists, per character holding units, its units by source: `Bolsas` (bags), `Banco` (bank), `Correo`
  (mail), `Subasta` (auction), and `Otro` for a source the panel does not know.
  The last line is the total on the account.
- **Session pool.** The searchable items are kept for the session. The pool is built on the first search of an open and only grows:
  an owned item enters it when its name is stored. A keystroke never walks the whole catalog.
- **Typing-correction limit.** Typing correction (`fuzzy`, one edit on words of 5+ letters when nothing else matched) runs only
  when the searchable pool has at most `MAX_FUZZY_POOL = 5000` entries (measured with `luajit -joff`: 3 ms worst case at 5,000
  entries, keeping the single-frame search under 5 ms). Larger pools skip the fuzzy fallback pass and keep normal wide matching.
- **Live refresh.** While the panel is open, a change of `INVENTORY_CHANGED` re-reads the owned counts and redraws the results.

## Keys

| Key       | Action                                                                                       |
| --------- | -------------------------------------------------------------------------------------------- |
| Type      | Searches the owned items; every owned item is listed while the box is empty.                 |
| Tab       | Sets the box to the name of the highlighted row, the caret at its end (the prototype's Tab). |
| Up / Down | Moves the selection through the rows.                                                        |
| Right     | Expands the details of the selected row.                                                     |
| Left      | Collapses the details of the selected row.                                                   |
| Enter     | Searches the selected row's item in the open Auction House and closes the finder.            |
| Escape    | Closes the finder.                                                                           |

Only one row is expanded at a time. The window has no footer: the list fills the window down to its bottom edge.

## Auction House

Enter searches the selected item through `AHFrame.ShowBuyItem`: the item is selected in the Buy tab, the same call the buy lists and
Deals make. It works only while the Auction House is open at the auctioneer (`Agio.AH.GetOpenHouse`). With the Auction House
closed, Enter does nothing: no browse mode, no toast, and the finder stays open (owner decision, 2026-12-17). When the item is
searched, the info toast "Abriendo «<item>» en la casa de subastas." (en: "Opening «<item>» in the Auction House.") is shown and the
finder closes.

## Logs

Module `finder`, through `Agio.Log`: `open` (info, the count of owned items), `open.combat` (info), `close` (debug,
the reason), `owned.read` (debug), `pool.built` (debug), `refresh` (debug), `expand` (debug), `complete` (debug, the Tab),
`shortcut.apply` (info, or warn when the key is taken: the reason, the outcome `unchanged`, `set`, `taken`, `disabled` or `no_key`,
and the operations), `shortcut.deferred` (info), `shortcut.adopt` (info), `ah.open` (info: the item id, whether the Auction House was open at the
auctioneer and whether it showed the item). No item name and no character name is logged.

## Tests

`tests/item_finder.lua` (run by `mise run test`): the pure rules (matching, ranking, the Tab text, the Auction House hand-off, the reserved keys, the shortcut plan and
the key combinations) and the list contents. The panel itself is covered by the in-game test (`docs/spec/06-TESTING-AND-LIVE-QA.md`).
