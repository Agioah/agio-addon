# Changelog

What changed for players in each version. The section of a version is also its text in CurseForge and in GitHub.

## 0.18.0

Tell us what fails at agioah.com/report or in the issues of the project on GitHub.

- Auction house: the profit column is calculated only with the middle click, in Buy and in Sell. The left click only
  selects.
- Auction house: buying a batch of one row shows its number of items.
- Auction house: buying a non-stackable item works again.
- Auction house: the quantity you typed stays after a purchase, in units and in stacks.
- Auction house: the Stack and Max buttons stay hidden for non-stackable items and for items whose stack size is not known yet.
- Auction house: on a non-stackable item, the middle click marks the cheapest profitable rows, and Comprar buys the cheapest one of them, one piece per click.
- Auction house: a category without results no longer stops the window.
- Auction house: when a price is over your limit, the quote bar turns red and says it. The confirmation is short.
- Notices are short. The Agio Sync notice no longer covers the screen.
- Disenchanting: Agio recognises the new items of the current game version that cannot be disenchanted.
- The windows show their opening animation, also the first time and when the game takes a moment to draw them.
- Agio is open source: the code is public under the GPL-3.0 license, and the addon carries its license and the credits
  of the projects it uses.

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
