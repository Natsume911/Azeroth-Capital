Azeroth Capital for Windows
===========================

Auction house and gold-making companion for World of Warcraft: Forever.

Install
  1. Extract this folder anywhere.
  2. Double-click install.cmd and answer four questions (region, ruleset,
     faction, language). Windows may warn about an unknown publisher: choose
     "More info", then "Run anyway".
  3. Start the game, enable "Azeroth Capital" under AddOns, log in, /reload.

What runs
  capital.exe sync, minimized, started with Windows. It downloads prices
  every hour (Data by Umbral Market) and, each time the game saves (/reload,
  logout), imports your characters and writes the addon's prices, lists and
  gear weights. The addon then shows prices and gear points in tooltips,
  fills Auctionator's shopping lists and reminds coming events.

Command line (in this folder)
  capital.exe sync --once      one round, then exit
  capital.exe plan             what to craft and buy
  capital.exe market <name>    prices of an item
  capital.exe --help           every command

Source, guide and issues: https://github.com/Natsume911/Azeroth-Capital
