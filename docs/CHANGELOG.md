# Changelog

What changed for players in each version. The section of a version is also its text in CurseForge and in GitHub.

## 0.19.0-beta1

This is a beta: tell us what fails at agioah.com/report.

### Prices

- Agio reads the prices that AHDB and Auctionator have already saved, by itself, when one of them is installed. They
  only fill what Agio does not know yet: a price read by Agio or by Agio Sync always wins when it is newer. They also
  fill the empty days of the price chart.
- The prices of TradeSkillMaster are read in the same way, with their real date. Prices with no date, older than 14 days
  or of the whole region are no longer shown as the price of your house.
- The reading is a separate module, Agio_Import. Without a compatible addon it is not loaded and takes no memory.
- Other addons get one notice when the prices of an auction house change, so they can refresh without asking Agio all
  the time.
- The side panel of the Auction House shows only what helps to decide: the item, the period, the chart, three coloured
  marks, up to four figures (normal price, sales a day, break-even and the cheapest time to buy) and the price in the
  three houses. A figure without data is not shown.
- **Cheapest** is the best weekday and 6-hour window to buy from real stored prices (14 days for weekdays, 3 days for
  hours); its tooltip gives the percentages and the best day to sell.
- **Sales/day** adds your own from the last 14 days when you have at least 3 sales.
- The marks under the chart say what each line is when you hover them; a click hides or shows it.
- The marks are hidden while the chart has no history. In a narrow panel or with large text the house prices become
  three rows, so a price is never cut, and the period picker moves under its label.
- Updating the addon no longer empties the prices and the history of Agio Sync: Agio keeps a copy of its own and uses
  it, with its real date, until the next sync. The update that brings the copy still empties them once, because there is
  no copy yet.
- If you play on several realms, that copy holds the realm Agio Sync is on and the last other realm you used.
- The prices and the history of Agio Sync take much less memory. Agio packs them in the background after a sync, a
  little at a time and never in combat, and the memory figure in the settings takes that into account.
- With both Agio Sync and the prices downloaded from the Agio website, each auction house shows the newest of the two.

### Deals

- Detail shows an estimated **Deposit (8 h)** line only when the destination house is the open one and the game marks
  the item as a commodity (gear and unknown items show **no data**); it does not change the profit or the order of the
  list.
- Detail shows a **Slow** note when an item sells less than one unit a day; nothing is shown without sales data.

### Full Scan

- When another addon has already asked the game for a full list, the Full Scan button says so, and Agio uses that result
  when it arrives.
- The tooltip says to keep the Auction House open until the scan ends. If you close it before the list arrives, the
  notice says that the next Full Scan may have to wait, and the button shows how long.
- New setting in Alerts, **Tell me when a Full Scan can be repeated**, off by default: one notice when the game's
  15-minute wait after a Full Scan is over, with the Auction House closed and out of combat.
- The scan gives way for a few seconds when you search, buy, post or cancel, and goes on by itself.
- On a trial account it says at once that a Full Scan does not work, instead of waiting two minutes.
- If the Auction House closes while the list is still arriving, the prices already read are kept, but the scan is no
  longer counted as complete.
- When the last Full Scan did not finish and you still have to wait for the next one, the button says **Continue**: it
  reads the auctions page by page with normal searches. It only starts with your click, gives way while you act and can
  be stopped. It does not count as a complete Full Scan. As soon as a Full Scan can be asked for, the button is **Full
  Scan** again.
- When the server does not answer a Full Scan in 120 s, the button also says **Continue**, until 15 minutes after you
  asked for it.
- The reading by pages ends as soon as you search or browse something else: it keeps what it read, says how many items
  it saved, and **Continue** starts it again from the first page while you wait for the next Full Scan. The items it
  reads never show up in the Buy tab, the quick list or the Sniper.

### Sniper

- The list shows only what the Auction House confirms is for sale. A lot that was sold, or that the game no longer
  confirms, leaves the list, and closing the Auction House empties it.
- The list holds at most the 200 most profitable lots, so it stays quick to read and to check.
- When Agio cannot tell whether a lot is still for sale, it says so and asks again, instead of saying that it is gone.
- Rows show a **Slow** label when an item sells less than one unit a day; nothing is shown without sales data.

### Auction House

- Sell: when there is little room, Post shows its icon and text, then the text, then only the icon, before it moves to a
  second line.
- Sell: the comparison with the NPC price now counts the deposit, for the duration you choose. A unit whose auction fee
  would be under 1 copper pays no fee: at the 5 % cut, that is a unit under 20 copper.
- If the game blocks a posting or a cancellation, Agio says so at once and does not count it as done.
- Settings > Auction House has a new section, **Ready-made lists**: the same cards, role chips, item preview panel and
  agioah.com link as step 7 of the welcome. Tick the lists you want and load them. One you deleted comes back, and one
  you have goes back to its original items. Favorites and your own lists are never touched. **Undo** of a deleted list
  still brings back your version after you load that list again, and no two lists end up with the same name. Finishing
  the welcome again no longer brings back items you removed.
- An item you move out of a ready-made list, or delete from it with "Edit as text", stays out when you open the list
  again, as it does when you remove it with its own button. Undo brings it back.
- Question and message boxes now show the **(A)** mark of the windows instead of the old grey icon, and follow changes
  of look and accent colour. The addon list icon also uses the **(A)** mark in copper.
- Buy and Sell lists: choosing the same order again turns it to descending, and once more back to ascending. The
  direction is saved with the order and shown with a single arrow head on the button and the active menu entry.
- Buy and Sell offers: a warning triangle appears before a unit price that costs less than half of what is normal among
  the first five offers, and Sell opens its price box on the next offer instead of the cheap one. The tooltip explains
  why and names the price Sell used.
- Sell: the "Your price" line in the competition list is now a thin line as tall as its tag, instead of a full row.
  Offers keep their height, and the line never overlaps their text.
- Buy: the refresh button dims with the reason beside it while the game is not taking requests, returns by itself when
  ready, and retries once if the game stays busy for more than 8 seconds. Clicking the dimmed button neither loses nor
  repeats a request.
- Buy: under the item name, equipment shows its item level and containers show their slot count and type when readable.
- The Auction House and the buy lists open centred together, so the lists no longer start off the screen.
- The price history and the item lists are prepared the first time you open the Auction House, no longer at every login.
- Buy lists: each item's menu now has **Tell me at this price...** to set, change or remove a target unit price. When a
  search, a refresh or a Full Scan reads the item at that price or less in the open Auction House, one in-game toast
  tells you (once per drop in each auction house, never for your own auctions or for another variant of the item, and
  without buying or searching on its own). Undo and **Edit as text** keep your alerts, and a price written with a
  thousands separator, such as 1.500g, is refused.

### Professions

- New Disenchant window (`/ag disenchant`): lists the bag items worth more in disenchant materials than at auction. One
  click on **Disenchant next** disenchants one item, always the one shown, and the window sums the materials you get.
- It leaves out epics, soulbound items, saved equipment sets, items locked by your bag addon, items with no auction
  price and the ones you hide, which you can bring back. It closes when combat starts.
- A click on an item of the Disenchant list opens the materials it can give, each with its amount and its chance.

### Search

- The search boxes accept words in any order, plurals, and names without their apostrophes, hyphens or small words such
  as "of". When nothing else matches, many of them also accept one wrong letter in a long word.
- A comma now separates several searches, as the semicolon does: "linen, copper" finds both. A full item name that has a
  comma still finds that item first.
- Buy: with several searches, every item for sale is listed with its current price, and an item is only shown as not for
  sale when the Auction House has answered for it. If the house does not answer for some items, Agio asks again and, in
  the end, says how many are missing.
- Mail rules, and the actions that take or send mail, still need each search word as one continuous text, so they never
  move an item by a loose match.

### Mail

- The mailbox reads the game's error messages again, such as full bags. Before, when the game refused a mail action,
  Agio noticed late and gave the wrong reason, and it did not try again after a database error of the game.

## 0.18.3

### Auction House

- Items that do not stack: the middle click now marks every auction at the price you click, not only that row. The
  cheaper ones that leave a profit stay in green, and a second middle click on any of them clears the mark.

### Hotfixes

- With "Ask" before buying, the items that do not stack can be bought again: the game blocked the purchase and the
  window stayed waiting. If the game ever blocks a purchase, Agio now says so at once.
- An item the Auction House does not answer for no longer loads forever: the list says there is no quote and that it
  waits for a new one. If one arrives it is shown, and if not, the wait ends with a message.
- Browse Auction House shows every item Agio knows, with or without a price, no longer stops at 300 per category, and loads as you
  scroll. By name the whole category is in order; by price or % of market it is ordered in parts, the first 300 items and then
  100 more at a time.
- Buy categories wait for the game's answer behind loading rows (also in Top sellers), then list only what is for sale, a page at
  a time as you scroll. Each page comes in your order, and the rows you already saw never move. The category tree hides its counts
  while the Auction House is open. If the game does not answer, the list says so and a click asks again.
- Buy search lists what the game answers first, and then the items Agio knows by that name that nobody sells right now, with their
  last known price.
- Agio uses less memory: it no longer keeps the price history of every item it reads.
- When the prices of a list are refreshed, the rows no longer jump: the list is ordered once at the end, with a quick fade.
- With Agio Sync, the bottom bar shows "SYNC" with the age of its prices instead of your last scan.
- A click on the category you are already seeing no longer loads it again.
- Sell: the NPC tag no longer comes and goes when you select an item, and the order by % of market works again.
- The first time you open the Auction House no category is picked and the list asks for one. After that, the last one stays while
  you play.
- Categories no longer have the "Manual" order, which was the name order: they use "Name". In Top sellers it is now called "Sales".

## 0.18.2

### Auction House

- The buy lists search finds an item by the name the client gives it: `lingote` also finds `Barra` (and `ingot` finds
  `bar`), every item that shares a name is offered, only items that can be auctioned are suggested, and the suggestions
  scroll with the mouse wheel and show their total.
- Top sellers now also appears at the neutral Auction House when the neutral house has sales data, ranked by the neutral
  house's own units sold per day instead of regional sales.
- Buy tab lists: an item's name uses all the free room of its row instead of being cut to leave an empty price column.
- Every price Agio reads from the Auction House stays as the most recent one after you close it: browse results, item and
  commodity searches, price refreshes, My Auctions, the Sniper and Full Scans. A newer price from Agio Sync still wins.
- Buying items that do not stack with the middle-click batch no longer reloads the offers after every purchase: the bought row
  just leaves the list. The offers are read again only when an auction changed or is gone, when nothing profitable is left, or
  when the row groups several equal auctions.
- The tooltip of the buy lists search says that items already in the selected list are not suggested.
- After a sale, the My Auctions tab blinks until you open it or close the Auction House, instead of flashing once.

### Deals

- The refresh button moved from the title bar to the right of the search box, in every section. It is always shown: when it
  cannot run it is dimmed, and its tooltip says why (no Auction House open, the route does not use the open house, or the list
  is empty).
- The refresh updates the prices of the items on screen: the section, the search and the filters you have set, with no limit
  on how many items.

### Fixes

- Some symbols showed as empty boxes in the game: the sort arrows, the change arrows of the summary and the menu symbol of the
  empty buy list group. They are icons or words now, and the empty group's text wraps to a second line instead of being cut.

### Professions

- Craft queue Materials and the floating Material list now subtract items already in your character's bags. Each row shows
  what you need, what you have in your bags, and what is left to buy; items you already have enough of are marked Complete
  with no cost or Search button, and cost totals and Auction House searches use only what is left to buy. Both views
  update live as your bags change.
- The craft queue goes down with every craft, from Agio or from the game's own window, and Materials and the floating
  list go down with it.
- Materials you buy at the Auction House come off what is left to buy at once: they show as In mail until you collect
  them.
- The floating Material list is much smaller: thin rows with what is missing, and the complete materials behind one
  line. Its height follows its rows, a magnifier in its title searches everything missing at once, and Escape does not
  close it.
- Searching materials at the Auction House leaves the Buy tab ready: the quantity field already holds the units you are missing.
- Changing profession is much faster, and going back to one is instant. The first time you open the professions window
  in a session, Agio reads your professions in the background. Open each profession once so Agio knows its recipes.
- On the game's general professions page Agio shows an empty page that asks you to choose a profession.
- Choosing a profession in Agio's selector opens it: the game used to block it.
- Professions Materials: the Search button no longer covers the end of the cost in any language or text size.
- Professions: enchanting recipes show their own icon in the recipes table and in the craft queue instead of a question
  mark.
- New setting in Professions, **Open Agio when you open a profession**, off by default: Agio opens beside the game's profession
  window and closes with it.
- Missing recipes: the search takes several terms separated by `;` and ignores accents, like every other search.
- Professions craft queue: **Craft all** makes the most your bags allow of the first queued recipe with one click, up to
  its queued count, and the queue goes down as each craft is confirmed. It is not shown while the next recipe is an
  enchant.

### Farm

- Compact view: the footer shows only the gold per hour and the number of items. The coins and the time stay in the full
  view, where they have a label.

### Mail

- The inbox is no longer refreshed by itself, so Open All never asks the server for more mail on its own. When mail is
  still on the server, the end of Open All says how many are left and to press Refresh. The new refresh button beside the
  search box fetches them: it blinks while more mail waits and the game allows a refresh, and it dims while a pass runs or
  the game is cooling down. The setting "Fetch the rest of the mail by itself" is removed.

## 0.18.1

### Languages

- Agio can be shown in German, French, Italian, Portuguese, Russian, Korean, Simplified and Traditional Chinese, besides
  Spanish and English. A language appears in the language list when its translation is complete. Automatic follows your game.
- Korean and Chinese texts use the game's own font for those characters.
- Item names come from the game in your language; Agio's own names show only until the game gives the name.
- Settings: a change of language is shown at once in every text of every page, the help lines included.

### Interface

- The columns of the auction house offer list: one Left / Center / Right control at the top of the block sets the alignment of
  every column at once, and the preview follows the alignment of each column.
- The buy lists stay with the Auction House: a click or a drag of the Auction House or of its lists brings both over every
  other Agio window (Deals, Accounting, Mail, Professions, settings, Find item and Welcome), and a window you
  click comes over both.
- Agio windows stack like the game's panels: a click anywhere in a window (its buttons and lists included) puts it over every
  other window, the game's bags and panels included, and a click on a bag brings it over Agio's windows. The minimap menu
  stays over all of them.
- The buy lists window is drawn whole after it opens or is minimised, and after it or the Auction House moves.
- Buy follows a scan: the catalogue and its categories count the items the scan priced, with no reload, and an open category
  shows the items it gains. A category with nothing for sale says so.
- Find item: an open item lists its characters and their units only, without the lines about old, incomplete or missing data.
- Find item: hovering an item of the list shows its game tooltip with the lines of Agio, as the Auction House lists do.
- Sell: the price box always opens on the lowest price for sale of the same item, your own auctions included. The recommended
  price, its Use button and its dots are gone.
- The auction house window opens 10% wider. A window you already moved or resized keeps its size.
- Browse Auction House: the Categories tab has a search box under the mode switch. It searches the names of all the items Agio knows, with
  no query to the auction house; an empty box brings the category back.
- Browse Auction House: items with no price quote are hidden from the category list, text search, best sellers, category
  counts and header count, and appear once a price arrives. The live auction house is unchanged.
- Auction House, best sellers: a text left in the search box no longer stops the list from loading.
- Auction house: the posting flight animation now works in the default tab navigation mode, and a live sale notice toast
  appears when an auction sells.
- My Auctions and Professions materials: item names no longer get stuck as `"…"` while item data loads or before a table lays out, and materials update automatically as soon as names arrive.
- Professions: the profession picker now includes Fishing alongside the crafting professions.
- Character registry: stores each logged-in character's ruleset from the game rules when available.

### Auction house, mail and inventory

- Auction House purchases in flight keep a late completion record when an unrelated game error occurs, and newer confirmed
  commodity purchases are never matched to an older timed-out record.
- Ask Mode confirmation modals for non-commodity items close cleanly on a mode change, `R` refresh or closing the Auction House.
- Cancelling an auction only releases the request lock when a cancellation owns it.
- Accounting records sold and expired auction mails reliably without depending on mailbox slot positions or marking a mail
  recorded before gold arrives or the attachment is removed, including items taken individually from the mail reader.
- Closing the mailbox during a multi-page mail scan no longer overwrites saved mail stock with partial data, and inventory
  totals include newly looted bag items right away.

## 0.18.0

Agio brings the auction house, mail, professions, farming and accounting of World of Warcraft: Forever into one addon.
Every action needs your click. Tell us what fails at agioah.com/report.

### First steps

- A short guided tour explains each window the first time you open it. The "?" in the title bar runs it again.
- The welcome offers ready-made shopping lists: raid consumables and cheap dungeon consumables for the roles you pick.
- The names of the lists that come with Agio follow the language you choose.
- The welcome tells you how to start with a price history: scan for several days, or download it from the Agio website.

### Performance

- The auction house does much less work when it opens, above all after new prices arrive.
- New prices no longer rebuild the whole item list: only the new items are added.
- The shopping lists window is drawn once when it opens, instead of four times.
- The daily background price reading waits until the window is open.
- Timing measures run only in debug mode, which is off by default. It is on the Data page of the configuration.

### Auction house

- Non-stackable items can be bought again, one per click. The middle click marks the profitable ones, and the buy button
  takes the cheapest first.
- The quantity you typed stays after a purchase. Stack and Max appear only on stackable items.
- With the auction house open, Shift + right click an item in your bags or another window to search it.
- Only the middle click calculates the profit. A batch of one row shows its quantity.
- The buy bar turns red when a price is over your limit. The post button says what is missing.
- A category without results no longer stops the window.
- My Auctions shows the name of every item as soon as the game has it.
- Titles, names and lists fit again at once when you change the size of the window or of the text.
- New icon next to the X of the game's own auction house: it brings you back to Agio.
- Best sellers needs sales data (Agio Sync or TradeSkillMaster), so it stays hidden without it.

### Shopping lists

- The lists open with the auction house. Minimize them to a strip, or drag them to the other side.
- The lists follow the auction house while you drag it, and stay whole on the screen when you drop it.
- Other addons can no longer change your lists. List items no longer keep a quantity or a maximum price.

### Sniper and Deals

- The Sniper works without Agio Sync. It compares each auction with your own usual price, from your Full Scans of the last
  14 days, and tells you when there are too few days and how to get more history.
- The BiS scan works without Agio Sync, with gear for levels 55 to 60. Agio Sync adds the complete list.
- Deals: an item that nobody sells leaves the list. Refresh checks every item of the route, with no Full Scan.
- Deals shows prices up to 10 hours old, and tells you to scan both auction houses when it has no prices.

### Prices and disenchanting

- Agio can now read price and 30-day history files downloaded from agioah.com without running Agio Sync.
- The price history that Agio records on its own is now saved between sessions, so the charts grow day by day.
- Prices from another desktop app show their real age, and are no longer hidden when Agio Sync has no price.
- New items that cannot be disenchanted no longer show a disenchant value.

### Mail, professions and windows

- Find item also finds what you keep in your bank and in your reagent bag. Open the bank once to read it.
- The game's own mailbox and profession window have an icon next to the X that opens Agio.
- New Mailbox page in the configuration. The gold you typed stays until you close the window.
- Shorter notices, visible opening animations, the size of a window while you resize it, and clearer help texts.
- Agio is open source (GPL-3.0).

## 0.18.0-beta1

This is a beta: tell us what fails at agioah.com/report.

Agio brings the auction house, mail, professions, farming and accounting of World of Warcraft: Forever into one addon.
Every window opens without Agio Sync. Every action needs your click.

### What is new for players

- Auction house: Buy, Sell, Sniper and My Auctions in one window, with shopping lists docked beside it.
- Mail: take all attachments and gold, send items by rule to your alts, and read the last 7 days of player mail.
- Accounting: overview with a gold chart, movements, items and farming sessions.
- Professions: the profit advisor, crafting, materials, a craft queue and cooldowns of your alts.
- Farm: a loot tracker in a full or compact window, with a loot feed and an alert for valuable loot.
- Deals, item tooltips and Find item (Ctrl+F by default).
- Looks: text size, accent, three layouts, and Spanish or English without a /reload.
- Compatibility: Auctionator's price API for other addons (left alone when Auctionator is installed).

### Commands

- `/agio config`, `/agio welcome`, `/agio farm`, `/agio deals`. The alias `/ag` works too.

### Agio Sync (optional, coming soon)

Agio Sync is an optional Windows app that is not available yet. It will add a longer price history, the prices of the
other auction houses and sales per day. Agio does not need it.
